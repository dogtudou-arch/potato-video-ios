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
    var lastActivity: Date?
    var receivedData: Bool?

    var status: String { status(at: Date()) }

    func isStalled(at now: Date) -> Bool {
        guard path == nil, error == nil, verifyOnly != true, let lastActivity else { return false }
        return now.timeIntervalSince(lastActivity) >= 60
    }

    func status(at now: Date) -> String {
        if path != nil { return "已下载" }
        if let error { return error }
        if verifyOnly == true { return "待核验" }
        let stalled = isStalled(at: now)
        if progress > 0 {
            let percent = progress < 0.01 ? "<1%" : "\(Self.percent(progress))%"
            return stalled ? "暂未收到新数据 · \(percent)" : "下载中 \(percent)"
        }
        if receivedData == true { return stalled ? "暂未收到新数据" : "下载中" }
        return stalled ? "仍在等待数据" : "等待下载"
    }

    private static func percent(_ value: Double) -> Int {
        Int((min(value, 0.99) * 100).nextUp)
    }

    // A positive transfer can arrive before AVFoundation knows the total.
    // Report it immediately, then throttle updates without losing liveness.
    mutating func recordTransfer(_ fraction: Double?, at now: Date) -> Bool {
        guard path == nil, error == nil, verifyOnly != true else { return false }
        if let fraction, !fraction.isFinite || fraction <= 0 { return false }
        let next = max(progress, min(fraction ?? 0, 0.99))
        if receivedData == true, let lastActivity, now.timeIntervalSince(lastActivity) < 5,
           (progress > 0 || next == 0), Self.percent(next) == Self.percent(progress) { return false }
        progress = next
        lastActivity = now
        receivedData = true
        return true
    }

    var needsNewAddress: Bool {
        guard let error else { return false }
        return ["401", "403", "404", "410"].contains { error.contains("HTTP " + $0) }
    }

    func refreshedEpisode(in list: [Episode]) -> Episode {
        guard let matched = VideoGroup.matchingEpisode(episode, in: list),
              VideoGroup.bookmarkKey(matched) == VideoGroup.bookmarkKey(episode) else { return episode }
        return Episode(name: episode.name, url: matched.url)
    }

    var file: URL? { LocalMedia.shared.file(path) }
}

// Episode identity is shared with favourites. Keep the original file and task
// IDs so a different source can detect a download without changing playback.
struct DownloadEpisodeState {
    enum Kind: Int { case retry, verify, queued, saved }
    let row: SavedEpisode
    let kind: Kind
    var canSelect: Bool { kind == .retry }
    var label: String {
        switch kind {
        case .saved: return "已下载"
        case .queued: return row.status
        case .verify: return "待核验"
        case .retry: return "失败，可重试"
        }
    }
}

private extension SavedEpisode {
    var paths: Set<String> {
        Set([path, pendingPath].compactMap { $0 } + (copies ?? []))
    }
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

    func states(for video: Video, in rows: [SavedEpisode],
                only episode: Episode? = nil) -> [String: DownloadEpisodeState] {
        let wanted = episode.map(VideoGroup.bookmarkKey)
        var result = [String: DownloadEpisodeState]()
        var works = [Video: Bool]()
        for row in rows {
            let matches = works[row.video] ?? VideoGroup.sameWork(video, row.video)
            works[row.video] = matches
            guard matches else { continue }
            let key = VideoGroup.bookmarkKey(row.episode)
            guard wanted == nil || key == wanted else { continue }
            let kind = stateKind(of: row)
            if let existing = result[key] {
                if existing.kind.rawValue > kind.rawValue { continue }
                if existing.kind == kind && (existing.row.video.id == video.id || row.video.id != video.id) {
                    continue
                }
            }
            result[key] = DownloadEpisodeState(row: row, kind: kind)
        }
        return result
    }

    private func stateKind(of row: SavedEpisode) -> DownloadEpisodeState.Kind {
        if media.file(row.path) != nil { return .saved }
        if row.verifyOnly == true { return .verify }
        if row.error != nil || row.path != nil { return .retry }
        return .queued
    }

    // The toolbar count and the actual retry use the same selection rules.
    // A failed copy on another source must never replace the chosen row.
    func retryCandidates(ids: Set<String>, from rows: [SavedEpisode]) -> [SavedEpisode] {
        guard !ids.isEmpty else { return [] }
        let candidates = rows.filter { ids.contains($0.id) && stateKind(of: $0) == .retry }
        guard !candidates.isEmpty else { return [] }
        let grouped = Dictionary(grouping: rows) { VideoGroup.bookmarkKey($0.episode) }
        var chosen = [String: [Video]]()
        return candidates.filter { row in
            let key = VideoGroup.bookmarkKey(row.episode)
            if chosen[key]?.contains(where: { VideoGroup.sameWork($0, row.video) }) == true { return false }
            if grouped[key]?.contains(where: {
                $0.id != row.id && VideoGroup.sameWork($0.video, row.video) && stateKind(of: $0) != .retry
            }) == true { return false }
            chosen[key, default: []].append(row.video)
            return true
        }
    }

    // Snapshot by ID. A progress update or a newly inserted row cannot change
    // the selection. Only unlink a package after its final reference is gone.
    func removing(ids: Set<String>, from rows: [SavedEpisode]) -> (remaining: [SavedEpisode], failed: Set<String>) {
        guard !ids.isEmpty else { return (rows, []) }
        var references = [String: Int]()
        var directOwners = [String: String]()
        for row in rows {
            for path in row.paths {
                references[path, default: 0] += 1
                if path.hasPrefix("Library/Application Support/Offline/" + row.id + ".") {
                    directOwners[path] = row.id
                }
            }
        }
        var failed = Set<String>()
        for row in rows where ids.contains(row.id) {
            let paths = row.paths
            do {
                for path in paths where references[path] == 1 {
                    try media.deleteFile(path, owner: directOwners[path] ?? row.id)
                }
                for path in paths { references[path, default: 0] -= 1 }
            } catch {
                failed.insert(row.id)
            }
        }
        return (rows.filter { !ids.contains($0.id) || failed.contains($0.id) }, failed)
    }

    // Files used by a different row may be the only valid offline copy of that work.
    func deleteFiles(_ paths: [String], owner: String, rows: [SavedEpisode]) throws {
        guard !paths.isEmpty else { return }
        let reserved = Set(rows.filter { $0.id != owner }.flatMap {
            [$0.path, $0.pendingPath].compactMap { $0 } + ($0.copies ?? [])
        })
        for path in Set(paths).subtracting(reserved) {
            try media.deleteFile(path, owner: owner)
        }
    }
}
