import Combine
import Foundation

@MainActor
final class DetailViewModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var video: Video
    @Published private(set) var episodes: [Episode] = []
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var requestID = 0

    private var requested: Video
    private var alternatives: [Video]
    private let fetchEpisodes: @MainActor (Video) async throws -> [Episode]

    init(video: Video, alternatives: [Video], fetchEpisodes: @escaping @MainActor (Video) async throws -> [Episode]) {
        let selected = alternatives.isEmpty ? VideoGroup.savedChoice(for: video) ?? video : video
        self.video = selected
        requested = selected
        self.alternatives = alternatives.isEmpty ? [video] : alternatives
        self.fetchEpisodes = fetchEpisodes
    }

    func options(in results: [Video]) -> [Video] {
        VideoGroup.containing(video, in: alternatives + results).videos
    }

    func select(_ source: Video, choices: [Video]) {
        requested = source
        alternatives = choices
        phase = .loading
        requestID += 1
    }

    // The player has already loaded this list and saved the source preference.
    func applyPlaybackSource(_ source: Video, episodes: [Episode], choices: [Video]) {
        requestID += 1
        alternatives = choices
        commit(source, episodes)
    }

    private func commit(_ source: Video, _ list: [Episode]) {
        requested = source
        video = source
        episodes = list
        phase = .ready
    }

    func load(onSourceChange: (Video) -> Void) async {
        guard !Task.isCancelled else { return }
        let target = requested
        if target.id == video.id && !episodes.isEmpty {
            if phase == .loading { phase = .ready }
            return
        }
        let id = requestID
        phase = .loading
        do {
            let list = try await fetchEpisodes(target)
            // A provider can finish after cancellation or a subsequent A → B → A switch.
            guard !Task.isCancelled, id == requestID else { return }
            guard !list.isEmpty else { throw URLError(.cannotParseResponse) }
            let changed = target.id != video.id
            commit(target, list)
            if changed { onSourceChange(target) }
        } catch {
            guard !Task.isCancelled, id == requestID else { return }
            requested = video
            phase = .failed(episodes.isEmpty ? "片源加载失败，请尝试切换片源。" : "新片源加载失败，已保留原片源。")
        }
    }
}
