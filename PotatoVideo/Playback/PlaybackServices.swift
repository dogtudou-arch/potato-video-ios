import Foundation

/// The playback coordinator receives only the operations it needs. The access
/// check receives only a refresh flag. Watch positions stay in local storage.
@MainActor struct PlaybackServices {
    let isActive: @MainActor () -> Bool
    let previouslyEnabled: @MainActor () -> Bool
    let canUse: @MainActor (_ force: Bool) async -> Bool
    let openAudio: @MainActor () -> Void
    let activateAudio: @MainActor () -> Bool
    let episodes: @MainActor (Video) async throws -> [Episode]
    let localEpisodes: @MainActor (Video) -> [Episode]
    let file: @MainActor (Video, Episode) -> URL?
    let fileUnavailable: @MainActor () -> Void
    let offset: @MainActor (Video, Episode) -> Double
    let save: @MainActor (Video, Episode, Double, Double, Episode?) -> Void
    let recordQuality: @MainActor (Video, Int) -> Void
}
