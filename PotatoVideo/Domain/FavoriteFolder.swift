import Foundation

struct FavoriteFolder: Identifiable, Codable {
    let id: UUID
    var name: String
    var videos: [Video]

    // Older folders only have id, name and videos. Marks belong to the
    // existing saved entry, even when playback switches to another source.
    var episodeMarks: [String: Set<String>]?

    func markedEpisodeKeys(for video: Video) -> Set<String> {
        guard let marks = episodeMarks,
              let saved = videos.first(where: { VideoGroup.sameWork($0, video) }) else { return [] }
        return marks[saved.id] ?? []
    }

    @discardableResult
    mutating func addEpisodes(_ episodes: [Episode], of video: Video) -> Bool {
        guard !episodes.isEmpty else { return false }
        let saved = videos.first { VideoGroup.sameWork($0, video) }
        let key = (saved ?? video).id
        var marks = episodeMarks ?? [:]
        let count = marks[key]?.count ?? 0
        marks[key, default: []].formUnion(episodes.map(VideoGroup.bookmarkKey))
        guard marks[key]?.count != count else { return false }
        if saved == nil { videos.append(video) }
        episodeMarks = marks
        return true
    }

    mutating func removeVideo(_ video: Video) {
        videos.removeAll { $0.id == video.id }
        episodeMarks?.removeValue(forKey: video.id)
        if episodeMarks?.isEmpty == true { episodeMarks = nil }
    }
}
