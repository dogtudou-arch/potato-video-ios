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

    @Published private(set) var switching = false
    var playing: Bool { wantsPlayback && !interrupted && !switching }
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
        if !switching && pendingTarget == nil { player?.play() }
    }

    func pause() {
        wantsPlayback = false
        player?.pause()
    }

    // AVPlayer.rate is already zero at the natural end. Our playback intent
    // distinguishes that event from seeking while paused. Consume it once.
    func consumePlaybackEnd(_ item: AVPlayerItem, seeking: Bool) -> Bool {
        guard item === player?.currentItem, playing, !seeking, pendingTarget == nil, !failed else { return false }
        pause()
        return true
    }

    func beginInterruption() { interrupted = true }

    func endInterruption(shouldResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        if !shouldResume { wantsPlayback = false }
        if playing && pendingTarget == nil { player?.play() }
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

    // Hold the old item at its actual position until the new stream has
    // completed a seek. Do not turn a user pause into a play request.
    func beginSwitch() -> Double? {
        guard !switching, let player, pendingTarget == nil else { return nil }
        player.pause()
        let time = player.currentTime().seconds
        guard time.isFinite, time >= 0 else {
            if playing { player.play() }
            return nil
        }
        switching = true
        return time
    }

    func finishSwitch(with replacement: AVPlayer? = nil, playNewEpisode: Bool = false) {
        guard switching else { return }
        if let replacement {
            replacement.volume = player?.volume ?? 1
            replacement.isMuted = player?.isMuted ?? false
            player?.replaceCurrentItem(with: nil)
            player = replacement
            if playNewEpisode { wantsPlayback = true }
        }
        switching = false
        if playing { player?.play() }
    }

    func close() {
        switching = false
        cancelSeek()
        pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        interrupted = false
    }
}

// AVPlayer can report readyToPlay before a remote seek is complete. Use a
// separate, paused candidate and a bounded wait. Cancelling a stalled seek
// must never remove the live player or write a zero to watch history.
@MainActor
final class SourcePreparation {
    enum Failure: Error { case unavailable, tooShort, cannotSeek, loadingTimedOut, seekTimedOut }
    private var seekCompleted: Bool?

    // Keep the preroll output alive until the display layer has taken over.
    // Detaching the last renderer in the middle of a handoff can leave HLS
    // advancing its clock without producing another frame.
    static func attach(_ player: AVPlayer?, to layer: AVPlayerLayer) {
        guard layer.player !== player else { return }
        layer.player = player
        if let item = player?.currentItem {
            for output in item.outputs where output is AVPlayerItemVideoOutput { item.remove(output) }
        }
    }

    func prepare(_ url: URL, at position: Double) async throws -> AVPlayer {
        try Task.checkCancellation()
        guard position.isFinite && position >= 0 else { throw Failure.cannotSeek }
        let item = AVPlayerItem(url: url)
        // This candidate is deliberately detached from the visible layer.
        // Supply a temporary video output so video-only streams can preroll.
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let next = AVPlayer(playerItem: item)
        var committed = false
        defer {
            if !committed {
                item.cancelPendingSeeks()
                next.replaceCurrentItem(with: nil)
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 18
        func waitForItem() async throws {
            try Task.checkCancellation()
            if item.status == .failed || next.status == .failed { throw Failure.unavailable }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                throw item.status == .readyToPlay ? Failure.seekTimedOut : Failure.loadingTimedOut
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        while item.status != .readyToPlay { try await waitForItem() }
        let length = item.duration.seconds
        guard !length.isFinite || length > position else { throw Failure.tooShort }
        if position > 0 {
            let target = CMTime(seconds: position, preferredTimescale: 600)
            let tolerance = CMTime(seconds: 0.2, preferredTimescale: 600)
            next.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] ok in
                Task { @MainActor in self?.seekCompleted = ok }
            }
            while seekCompleted == nil { try await waitForItem() }
            let actual = next.currentTime().seconds
            guard seekCompleted == true, actual.isFinite, abs(actual - position) <= 1 else {
                throw Failure.cannotSeek
            }
        }
        try Task.checkCancellation()
        guard item.status == .readyToPlay, next.status != .failed else { throw Failure.unavailable }
        committed = true
        return next
    }
}
