import AVFoundation
import Combine

// The same AVPlayer transport runs in the app and in the local-media smoke test.
@MainActor final class PlaybackTransport: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var pendingTarget: Double?
    @Published private(set) var wantsPlayback = false
    @Published private(set) var interrupted = false
    let nextBuffer = NextEpisodeBuffer()
    private var seekTask: Task<Void, Never>?

    @Published private(set) var switching = false
    @Published private(set) var activeScene = true
    var playing: Bool { activeScene && wantsPlayback && !interrupted && !switching }
    var failed: Bool { player?.status == .failed || player?.currentItem?.status == .failed }

    func open(_ url: URL, at position: Double) {
        let volume = player?.volume ?? 1
        let muted = player?.isMuted ?? false
        close()
        // Let AVFoundation resolve its own downloaded HLS package and timing.
        let next = AVPlayer(playerItem: StreamingBuffer.makeItem(url))
        if !url.isFileURL { next.automaticallyWaitsToMinimizeStalling = true }
        next.volume = volume
        next.isMuted = muted
        player = next
        wantsPlayback = true
        if position > 0 && position.isFinite {
            seek(to: position, coalesce: false)
        } else {
            if playing { next.play() }
        }
    }

    func play() {
        interrupted = false
        wantsPlayback = true
        if playing && pendingTarget == nil { player?.play() }
    }

    func pause() {
        nextBuffer.reset()
        wantsPlayback = false
        player?.pause()
    }

    // AVPlayer.rate is already zero at the natural end. Our playback intent
    // distinguishes that event from seeking while paused. Consume it once.
    func consumePlaybackEnd(_ item: AVPlayerItem, seeking: Bool) -> Bool {
        guard item === player?.currentItem, playing, !seeking, pendingTarget == nil, !failed else { return false }
        // Keep the prepared item for the imminent handoff.
        wantsPlayback = false
        player?.pause()
        return true
    }

    // Keep user intent separate from iOS pausing the player. Seek and
    // source-switch completions must not restart playback in the background.
    func setActive(_ active: Bool) {
        activeScene = active
        if !active {
            nextBuffer.reset()
            player?.pause()
        }
    }

    func beginInterruption() {
        nextBuffer.reset()
        interrupted = true
        player?.pause()
    }

    func endInterruption(shouldResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        if !shouldResume { pause() }
        if playing && pendingTarget == nil { player?.play() }
    }

    func seek(to target: Double, coalesce: Bool = true) {
        guard let player, let item = player.currentItem, target.isFinite else { return }
        nextBuffer.reset()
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
    func beginSwitch(fallback: Double? = nil) -> Double? {
        guard !switching, let player, pendingTarget == nil else { return nil }
        player.pause()
        let observed = player.currentTime().seconds
        let time = (failed || !observed.isFinite) ? (fallback ?? observed) : observed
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
