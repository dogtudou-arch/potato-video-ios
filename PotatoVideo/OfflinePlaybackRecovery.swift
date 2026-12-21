import AVFoundation
import Combine

// Time without progress is a reason to offer help, not permission to pause
// playback, throw away a buffering item, or change the user's position.
struct OfflinePlaybackRecovery {
    private var lastPosition: Double?
    private var since: Double?

    mutating func suspend() { self = Self() }

    mutating func needsHelp(now: Double, position: Double?, failed: Bool) -> Bool {
        if failed { return true }
        if let position, position.isFinite {
            if let lastPosition, abs(position - lastPosition) > 0.04 { since = now }
            lastPosition = position
        }
        if since == nil { since = now }
        return now - (since ?? now) >= 12
    }
}

// The same AVPlayer transport runs in the app and in the local-media smoke test.
@MainActor final class PlaybackTransport: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var pendingTarget: Double?
    @Published private(set) var wantsPlayback = false
    @Published private(set) var interrupted = false
    private var seekTask: Task<Void, Never>?

    var playing: Bool { wantsPlayback && !interrupted }
    var failed: Bool { player?.status == .failed || player?.currentItem?.status == .failed }

    func open(_ url: URL, at position: Double) {
        let volume = player?.volume ?? 1
        close()
        // Let AVFoundation resolve its own downloaded HLS package and timing.
        let next = AVPlayer(playerItem: AVPlayerItem(url: url))
        next.volume = volume
        player = next
        wantsPlayback = true
        if position > 0 && position.isFinite {
            seek(to: position, coalesce: false)
        } else {
            next.play()
        }
    }

    func play() {
        interrupted = false
        wantsPlayback = true
        if pendingTarget == nil { player?.play() }
    }

    func pause() {
        wantsPlayback = false
        player?.pause()
    }

    func beginInterruption() { interrupted = true }

    func endInterruption(shouldResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        if !shouldResume { wantsPlayback = false }
        if wantsPlayback && pendingTarget == nil { player?.play() }
    }

    func seek(to target: Double, coalesce: Bool = true) {
        guard let player, let item = player.currentItem, target.isFinite else { return }
        cancelSeek()
        pendingTarget = max(0, target)
        let destination = CMTime(seconds: max(0, target), preferredTimescale: 600)
        seekTask = Task { @MainActor [weak self] in
            if coalesce {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled, self?.player === player, player.currentItem === item else { return }
            // Use the system's normal keyframe tolerance. Never pre-pause or
            // wait for readyToPlay before making the initial seek.
            _ = await player.seek(to: destination)
            guard !Task.isCancelled, let self, self.player === player, player.currentItem === item else { return }
            // Even an interrupted seek must release this pending position.
            self.pendingTarget = nil
            self.seekTask = nil
            if self.playing { player.play() }
        }
    }

    private func cancelSeek() {
        seekTask?.cancel()
        seekTask = nil
        if pendingTarget != nil {
            player?.currentItem?.cancelPendingSeeks()
            pendingTarget = nil
        }
    }

    func close() {
        cancelSeek()
        pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        interrupted = false
    }
}
