import AVFoundation
import Combine

// Skip settings describe one work, not a fixed duration. Ignore them on
// trailers/short extras if the two trims would consume almost the whole item.
struct EpisodeTrim: Equatable {
    var intro = 0
    var outro = 0

    func usable(_ duration: Double) -> Bool {
        duration.isFinite && duration > 0 &&
            duration - Double(intro + outro) >= min(30, duration * 0.25)
    }

    func start(_ bookmark: Double, duration: Double) -> Double {
        guard intro > 0, usable(duration) else { return bookmark }
        return max(bookmark, Double(intro))
    }

    func end(_ duration: Double) -> Double {
        usable(duration) ? duration - Double(outro) : duration
    }
}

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

    @Published private(set) var speed: Float = 1

    private func configureRate(_ target: AVPlayer) {
        if #available(iOS 16.0, macOS 13.0, *) { target.defaultRate = speed }
    }

    func setSpeed(_ rate: Float) {
        guard rate.isFinite, (0.5...3.0).contains(rate) else { return }
        speed = rate
        guard let player else { return }
        configureRate(player)
        if playing && pendingTarget == nil && !failed && player.rate != 0 {
            player.rate = rate
        }
    }

    func open(_ url: URL, at position: Double, trim: EpisodeTrim = EpisodeTrim()) {
        let volume = player?.volume ?? 1
        let muted = player?.isMuted ?? false
        close()
        // Let AVFoundation resolve its own downloaded HLS package and timing.
        let next = AVPlayer(playerItem: StreamingBuffer.makeItem(url))
        if !url.isFileURL { next.automaticallyWaitsToMinimizeStalling = true }
        next.volume = volume
        next.isMuted = muted
        configureRate(next)
        player = next
        wantsPlayback = true
        if position.isFinite && (position > 0 || trim.intro > 0) {
            seek(to: position, coalesce: false, trim: trim)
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

    func seek(to target: Double, coalesce: Bool = true, trim: EpisodeTrim = EpisodeTrim()) {
        guard let player, let item = player.currentItem, target.isFinite else { return }
        nextBuffer.reset()
        cancelSeek()
        pendingTarget = max(0, target)
        seekTask = Task { @MainActor [weak self] in
            if coalesce {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled, self?.player === player, player.currentItem === item else { return }
            // Check the actual item before jumping over an opening. Do not
            // wait indefinitely on a broken stream or delay ordinary seeks.
            if Double(trim.intro) > target {
                for _ in 0..<60 where item.status == .unknown {
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
            guard !Task.isCancelled, self?.player === player, player.currentItem === item else { return }
            let start = trim.start(max(0, target), duration: item.duration.seconds)
            let destination = CMTime(seconds: start, preferredTimescale: 600)
            if start > target {
                let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
                _ = await player.seek(to: destination, toleranceBefore: tolerance, toleranceAfter: tolerance)
            } else if start > 0 || trim.intro == 0 {
                _ = await player.seek(to: destination)
            }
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
            configureRate(replacement)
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
