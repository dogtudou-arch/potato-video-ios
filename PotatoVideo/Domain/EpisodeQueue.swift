import Foundation

// Resolve once per selection, not on every playback clock update.
struct EpisodeQueue {
    let current: Episode
    let episodes: [Episode]
    let previous: Episode?
    let next: Episode?
    let localOnly: Bool

    var autoplayNext: Episode? {
        guard let next, VideoGroup.consecutive(current, next) else { return nil }
        return next
    }

    init(_ current: Episode, in episodes: [Episode], localOnly: Bool = false) {
        self.current = current
        self.episodes = episodes
        self.localOnly = localOnly
        previous = VideoGroup.neighbor(of: current, in: episodes, direction: -1)
        next = VideoGroup.neighbor(of: current, in: episodes, direction: 1)
    }
}
