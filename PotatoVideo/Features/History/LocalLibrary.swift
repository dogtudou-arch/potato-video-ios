import Combine
import Foundation

@MainActor final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()
    private static let key = "local-watch-v1"
    private let defaults: UserDefaults
    @Published private(set) var recent: [Watched]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recent = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([Watched].self, from: $0)
        } ?? []
    }

    func lastWatched(_ video: Video) -> Watched? {
        recent.first { $0.video.id == video.id || VideoGroup.sameWork($0.video, video) }
    }

    func offset(_ video: Video, _ episode: Episode) -> Double {
        lastWatched(video)?.position(for: episode) ?? 0
    }

    func save(_ video: Video, _ episode: Episode, _ seconds: Double, _ duration: Double, next: Episode? = nil) {
        var item = Watched(video: video, episode: episode, seconds: seconds, duration: duration)
        item.carryPositions(from: lastWatched(video))
        if item.finished { item.nextEpisode = next }
        recent = [item] + recent.filter { $0.id != video.id && !VideoGroup.sameWork($0.video, video) }.prefix(99)
        persist()
    }

    func remove(_ id: String? = nil) {
        recent.removeAll { id == nil || $0.id == id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(recent) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
