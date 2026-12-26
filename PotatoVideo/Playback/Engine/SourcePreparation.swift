import AVFoundation
import Combine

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

    func prepare(_ url: URL, at bookmark: Double, preloading: Bool = false,
                 trim: EpisodeTrim = EpisodeTrim()) async throws -> AVPlayer {
        try Task.checkCancellation()
        guard bookmark.isFinite && bookmark >= 0 else { throw Failure.cannotSeek }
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
        let position = trim.start(bookmark, duration: length)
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
