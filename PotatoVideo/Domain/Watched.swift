import Foundation

struct Watched: Identifiable, Codable {
    let video: Video
    let episode: Episode
    let seconds: Double
    let duration: Double
    // Optional so old history rows still decode. Each work continues to have
    // just one visible history row. Deleting it also deletes all its bookmarks.
    var otherPositions: [String: Double]?
    var otherDurations: [String: Double]?
    var completedKeys: Set<String>?
    var nextEpisode: Episode?
    var id: String { video.id }
    var finished: Bool { duration > 0 && seconds >= duration - min(5, duration * 0.05) }

    func finished(_ target: Episode) -> Bool {
        let key = VideoGroup.bookmarkKey(target)
        if key == VideoGroup.bookmarkKey(episode) { return finished }
        return completedKeys?.contains(key) == true
    }

    func fraction(for target: Episode) -> Double? {
        if finished(target) { return 1 }
        let key = VideoGroup.bookmarkKey(target)
        let length = key == VideoGroup.bookmarkKey(episode) ? duration : otherDurations?[key]
        guard let length, length > 0 else { return nil }
        return min(1, max(0, position(for: target) / length))
    }

    // Never drop a row from the home screen. A movie, a completed finale
    // or an old record with no known next episode can always be replayed.
    var resumeEpisode: Episode {
        guard finished, let nextEpisode, VideoGroup.consecutive(episode, nextEpisode),
              !finished(nextEpisode) else { return episode }
        return nextEpisode
    }

    func position(for target: Episode) -> Double {
        let key = VideoGroup.bookmarkKey(target)
        if key == VideoGroup.bookmarkKey(episode) { return finished ? 0 : seconds }
        return otherPositions?[key] ?? 0
    }

    mutating func carryPositions(from previous: Watched?) {
        guard let previous else { return }
        var positions = previous.otherPositions ?? [:]
        var durations = previous.otherDurations ?? [:]
        var completed = previous.completedKeys ?? []
        let old = VideoGroup.bookmarkKey(previous.episode)
        let current = VideoGroup.bookmarkKey(episode)
        if old != current {
            if previous.finished {
                completed.insert(old)
            } else if previous.seconds > 0 {
                positions[old] = previous.seconds
                if previous.duration > 0 { durations[old] = previous.duration }
            }
        }
        // The current episode's own clock is authoritative, even on rewatch.
        positions.removeValue(forKey: current)
        durations.removeValue(forKey: current)
        completed.remove(current)
        otherPositions = positions.isEmpty ? nil : positions
        otherDurations = durations.isEmpty ? nil : durations
        completedKeys = completed.isEmpty ? nil : completed
    }

    var status: String {
        if finished { return "已看完" }
        return String(format: "看到 %02d:%02d", Int(seconds)/60, Int(seconds)%60)
    }
}
