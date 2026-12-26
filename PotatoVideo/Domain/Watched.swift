import Foundation

struct Watched: Identifiable, Codable {
    let video: Video
    let episode: Episode
    let seconds: Double
    let duration: Double
    // Optional so old history rows still decode. Each work continues to have
    // just one visible history row. Deleting it also deletes all its bookmarks.
    var otherPositions: [String: Double]?
    var id: String { video.id }
    var finished: Bool { duration > 0 && seconds >= duration - min(5, duration * 0.05) }
    func position(for target: Episode) -> Double {
        let key = VideoGroup.bookmarkKey(target)
        if key == VideoGroup.bookmarkKey(episode) { return finished ? 0 : seconds }
        return otherPositions?[key] ?? 0
    }

    mutating func carryPositions(from previous: Watched?) {
        guard let previous else { return }
        var positions = previous.otherPositions ?? [:]
        let old = VideoGroup.bookmarkKey(previous.episode)
        let current = VideoGroup.bookmarkKey(episode)
        if old != current && !previous.finished && previous.seconds > 0 {
            positions[old] = previous.seconds
        } else {
            positions.removeValue(forKey: old)
        }
        positions.removeValue(forKey: current)
        otherPositions = positions.isEmpty ? nil : positions
    }

    var status: String {
        if finished { return "已看完" }
        return String(format: "看到 %02d:%02d", Int(seconds)/60, Int(seconds)%60)
    }
}
