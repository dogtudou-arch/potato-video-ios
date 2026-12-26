import Foundation

struct SavedEpisode: Identifiable, Codable {
    var id = UUID().uuidString
    let video: Video
    let episode: Episode
    var path: String?
    var pendingPath: String?
    var copies: [String]?
    var verifyOnly: Bool?
    var error: String?
    var progress: Double = 0
    var status: String {
        if path != nil { return "已下载" }
        if let error { return error }
        return progress > 0 ? "下载中 \(Int(progress * 100))%" : "等待下载"
    }
    var file: URL? { LocalMedia.shared.file(path) }
}

// Keep the background session's row IDs and relative paths across app upgrades.
struct DownloadIndex {
    private static let key = "local-downloads-v1"
    let defaults: UserDefaults
    let media: LocalMedia

    init(defaults: UserDefaults = .standard, media: LocalMedia = .shared) {
        self.defaults = defaults
        self.media = media
    }

    func load() -> [SavedEpisode] {
        guard let data = defaults.data(forKey: Self.key),
              var rows = try? JSONDecoder().decode([SavedEpisode].self, from: data) else { return [] }
        for i in rows.indices where rows[i].path != nil && media.file(rows[i].path) == nil {
            rows[i].path = nil
            rows[i].error = "文件已失效"
        }
        return rows
    }

    func save(_ rows: [SavedEpisode]) {
        guard let data = try? JSONEncoder().encode(rows) else { return }
        defaults.set(data, forKey: Self.key)
    }

    // Files used by a different row may be the only valid offline copy of that work.
    func deleteFiles(_ paths: [String], owner: String, rows: [SavedEpisode]) throws {
        let reserved = Set(rows.filter { $0.id != owner }.flatMap {
            [$0.path, $0.pendingPath].compactMap { $0 } + ($0.copies ?? [])
        })
        for path in Set(paths).subtracting(reserved) {
            try media.deleteFile(path, owner: owner)
        }
    }
}
