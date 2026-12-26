import AVFoundation
import Combine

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
