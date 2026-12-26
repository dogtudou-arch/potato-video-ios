import AVFoundation
import Combine
import Network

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

// Configure the AVPlayerItem that actually plays, including the item staged
// for a source or episode transition. Do not start a separate HTTP downloader.
enum StreamingBuffer {
    private static let network: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in }
        monitor.start(queue: DispatchQueue(label: "potato.video.buffer-policy"))
        return monitor
    }()

    static func target(expensive: Bool, constrained: Bool) -> Double {
        constrained ? 15 : (expensive ? 30 : 90)
    }

    // Give the current stream priority. On metered paths only prepare
    // the next item when almost the entire tail is already playable.
    static func shouldPreload(duration: Double, position: Double, ahead: Double,
                              expensive: Bool, constrained: Bool) -> Bool {
        guard !constrained, duration.isFinite, duration > 0, position.isFinite,
              position > 0, ahead.isFinite, ahead > 0 else { return false }
        let remaining = duration - position
        let window = min(duration * 0.25, expensive ? 18 : 60)
        return remaining > 0 && remaining <= window && ahead + 0.5 >= min(remaining, 24)
    }

    static var permitsPreload: Bool {
        let path = network.currentPath
        return path.status == .satisfied && !path.isConstrained
    }

    static func canPreload(duration: Double, position: Double, ahead: Double) -> Bool {
        let path = network.currentPath
        return path.status == .satisfied &&
            shouldPreload(duration: duration, position: position, ahead: ahead,
                          expensive: path.isExpensive, constrained: path.isConstrained)
    }

    static func tune(_ item: AVPlayerItem) {
        let path = network.currentPath
        let seconds = target(expensive: path.isExpensive || path.status != .satisfied,
                             constrained: path.isConstrained)
        if item.preferredForwardBufferDuration != seconds {
            item.preferredForwardBufferDuration = seconds
        }
    }

    static func makeItem(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        if !url.isFileURL { tune(item) }
        return item
    }

    // Ranges left behind by a seek may be disconnected from the current
    // playhead. Only count media that can be played without crossing a hole.
    static func ahead(at position: Double, ranges: [CMTimeRange]) -> Double {
        guard position.isFinite, position >= 0 else { return 0 }
        var end = position
        for range in ranges.sorted(by: { $0.start.seconds < $1.start.seconds }) {
            let start = range.start.seconds
            let stop = range.end.seconds
            guard start.isFinite, stop.isFinite, stop > start else { continue }
            if start > end + 0.05 { break }
            end = max(end, stop)
        }
        return end - position
    }

    static func ahead(_ item: AVPlayerItem, at position: Double) -> Double {
        ahead(at: position, ranges: item.loadedTimeRanges.map { $0.timeRangeValue })
    }
}

// A network stall is not a user pause. Let AVPlayer fill short gaps, try
// usable buffered frames once, and only reopen a dead stream once per stall.
struct StreamRecovery {
    enum Action: Equatable { case wait, resume, reconnect, offerRetry }
    private var lastTime: Double?
    private var lastEnd: Double = 0
    private var stalledSince: Double?
    private var idleSince: Double?
    private var failureSince: Double?
    private var triedPlaying = false
    private var retriedAt: Double?

    mutating func suspend() {
        let retry = retriedAt
        self = Self()
        retriedAt = retry
    }

    mutating func sample(now: Double, position: Double, ahead: Double, failed: Bool,
                         waiting: Bool, canResume: Bool) -> Action {
        guard position.isFinite, position >= 0 else { return .wait }
        if let retry = retriedAt, position >= retry + 15 { retriedAt = nil }
        if lastTime == nil || abs(position - (lastTime ?? position)) > 0.05 {
            stalledSince = now
            idleSince = now
            lastTime = position
            lastEnd = position + ahead
            triedPlaying = false
        }
        if position + ahead > lastEnd + 0.05 {
            lastEnd = position + ahead
            idleSince = now
        }
        if failed {
            if failureSince == nil { failureSince = now }
        } else {
            failureSince = nil
        }
        let stalled = now - (stalledSince ?? now)
        if !failed, waiting, canResume, ahead >= 4, stalled >= 3, !triedPlaying {
            triedPlaying = true
            // A late seek can make the existing buffer playable at the
            // timeout boundary. Give the player time to actually resume.
            idleSince = now
            return .resume
        }
        // Growing ranges mean the existing request is still working. A
        // terminal AVPlayer error cannot recover by just waiting for data.
        let dead = failed ? now - (failureSince ?? now) >= 2 : now - (idleSince ?? now) >= 18
        guard dead else { return .wait }
        if retriedAt != nil || (!failed && ahead >= 4) { return .offerRetry }
        retriedAt = position
        suspend()
        return .reconnect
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
    var playing: Bool { wantsPlayback && !interrupted && !switching }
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
            next.play()
        }
    }

    func play() {
        interrupted = false
        wantsPlayback = true
        if !switching && pendingTarget == nil { player?.play() }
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

    func beginInterruption() {
        nextBuffer.reset()
        interrupted = true
    }

    func endInterruption(shouldResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        if !shouldResume { wantsPlayback = false }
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

    func prepare(_ url: URL, at position: Double, preloading: Bool = false) async throws -> AVPlayer {
        try Task.checkCancellation()
        guard position.isFinite && position >= 0 else { throw Failure.cannotSeek }
        let item = StreamingBuffer.makeItem(url)
        if preloading && !url.isFileURL { item.preferredForwardBufferDuration = 12 }
        // This candidate is deliberately detached from the visible layer.
        // Supply a temporary video output so video-only streams can preroll.
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let next = AVPlayer(playerItem: item)
        if !url.isFileURL { next.automaticallyWaitsToMinimizeStalling = true }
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
        while item.status != .readyToPlay || (preloading && next.status != .readyToPlay) {
            try await waitForItem()
        }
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

// Only one detached, paused player. The foreground player keeps its layer,
// audio and watch history until the exact source/episode/bookmark is adopted.
@MainActor final class NextEpisodeBuffer {
    private struct Key: Equatable {
        let videoID: String
        let episodeID: String
        let url: URL
        let position: Double
    }

    private var key: Key?
    private var preparation: Task<Void, Never>?
    private(set) var player: AVPlayer?
    var attempted: Bool { key != nil }

    func warm(videoID: String, episodeID: String, url: URL, position: Double) {
        let target = Key(videoID: videoID, episodeID: episodeID, url: url, position: position)
        guard key != target else { return }
        reset()
        guard !url.isFileURL else { return }
        key = target
        preparation = Task { @MainActor [weak self] in
            // Remember a failed attempt until reset instead of retrying on every tick.
            let loader = SourcePreparation()
            guard let candidate = try? await loader.prepare(url, at: position, preloading: true)
            else { return }
            guard !Task.isCancelled, let self, self.key == target else {
                candidate.replaceCurrentItem(with: nil)
                return
            }
            candidate.isMuted = true
            self.player = candidate
            candidate.preroll(atRate: 1) { _ in }
        }
    }

    func take(videoID: String, episodeID: String, url: URL, position: Double) -> AVPlayer? {
        defer { reset() }
        guard key == Key(videoID: videoID, episodeID: episodeID, url: url, position: position),
              let candidate = player, candidate.status == .readyToPlay,
              let item = candidate.currentItem, item.status == .readyToPlay,
              abs(candidate.currentTime().seconds - position) <= 1 else { return nil }
        player = nil
        candidate.cancelPendingPrerolls()
        StreamingBuffer.tune(item)
        return candidate
    }

    func reset() {
        preparation?.cancel()
        preparation = nil
        key = nil
        player?.cancelPendingPrerolls()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
