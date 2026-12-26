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
    var downloadedBytes: Int64?
    var queuePosition: Int?
    var awaitingStart: Bool?
    var startedAt: Date?
    var recovering: Bool?

    func canRecover(at now: Date) -> Bool {
        guard error == "下载中断", verifyOnly != true, path == nil,
              recovering != true, let lastActivity else { return false }
        return (0...7200).contains(now.timeIntervalSince(lastActivity))
    }

    func recovery(from sample: LocalMedia.TransferSample?) -> SavedEpisode? {
        guard error == "下载中断", verifyOnly != true, path == nil else { return nil }
        // If the system lost the file, never silently redownload a partial episode.
        guard sample != nil || ((downloadedBytes ?? 0) == 0 && progress == 0 && receivedData != true && pendingPath == nil)
        else { return nil }
        var result = SavedEpisode.queued(video: video, episode: episode)
        result.pendingPath = sample?.path
        result.downloadedBytes = sample?.bytes
        result.recovering = true
        result.lastActivity = lastActivity
        if sample != nil { result.progress = progress }
        return result
    }

    static func queued(video: Video, episode: Episode) -> Self {
        SavedEpisode(video: video, episode: episode, queuePosition: Int.max, awaitingStart: true)
    }

    var pending: Bool { path == nil && error == nil && verifyOnly != true }
    var queued: Bool { pending && queuePosition != nil }

    func secondsWithoutData(at now: Date) -> Int {
        guard let lastActivity else { return 0 }
        return max(0, Int(now.timeIntervalSince(lastActivity)))
    }

    func detail(at now: Date) -> String? {
        guard pending else { return nil }
        var fields = [String]()
        if let bytes = downloadedBytes, bytes > 0 {
            let value = bytes < 1_000_000
                ? String(format: "%.1f KB", Double(bytes) / 1_000)
                : String(format: "%.1f MB", Double(bytes) / 1_000_000)
            fields.append("已下载 " + value)
        }
        if !queued {
            let elapsed = secondsWithoutData(at: now)
            if elapsed >= 15 {
                fields.append("\(elapsed) 秒未收到新数据")
            } else if receivedData == true {
                fields.append("刚刚有进度")
            } else {
                fields.append(downloadedBytes != nil ? "正在恢复下载" : "正在连接片源")
            }
        }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    var status: String { status(at: Date()) }

    func isStalled(at now: Date) -> Bool {
        pending && !queued && secondsWithoutData(at: now) >= 60
    }

    func status(at now: Date) -> String {
        if path != nil { return "已下载" }
        if let error { return error }
        if verifyOnly == true { return "待核验" }
        if let queuePosition {
            let place = queuePosition == Int.max ? "排队中" : "排队中 · 第 \(queuePosition) 位"
            return progress >= 0.01 ? "\(place) · \(Self.percent(progress))%" : place
        }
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
    mutating func recordTransfer(_ fraction: Double?, bytes: Int64? = nil, at now: Date) -> Bool {
        guard pending, awaitingStart != true else { return false }
        let positive = fraction.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let next = max(progress, min(positive ?? 0, 0.99))
        let count = bytes ?? 0
        let grew = count > (downloadedBytes ?? 0)
        // A poll, repeated callback or a smaller restored sample is not new traffic.
        guard grew || next > progress || (fraction == nil && bytes == nil) else { return false }
        if receivedData == true, let lastActivity, now.timeIntervalSince(lastActivity) < 2,
           (progress > 0 || next == 0), Self.percent(next) == Self.percent(progress),
           !grew || (fraction != nil && downloadedBytes != nil) { return false }
        if grew { downloadedBytes = count }
        progress = next
        lastActivity = max(lastActivity ?? now, now)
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

// A presentation-only view of each page. Preserve original row IDs,
// paths and source choices for playback, selection and deletion.
struct DownloadGroup: Identifiable {
    let id: String
    let rows: [SavedEpisode]
    let isSeries: Bool

    // An offline player receives just the tapped folder. Resolve duplicates
    // in favour of the selected copy without hiding any files in the list.
    static func playbackRows(for selected: SavedEpisode, in items: [SavedEpisode]) -> [SavedEpisode] {
        guard let group = completed(items).first(where: { $0.rows.contains { $0.id == selected.id } }),
              group.isSeries else { return [selected] }
        var seen = Set<String>()
        let selectedKey = VideoGroup.bookmarkKey(selected.episode)
        return group.rows.filter { row in
            let key = VideoGroup.bookmarkKey(row.episode)
            if key == selectedKey { return row.id == selected.id }
            return seen.insert(key).inserted
        }
    }

    static func completed(_ items: [SavedEpisode]) -> [DownloadGroup] {
        groups(in: items, completed: true)
    }

    static func transfers(_ items: [SavedEpisode]) -> [DownloadGroup] {
        // Keep active titles first, then queued titles in queue order. Speed
        // changes must not move a folder while the user is tapping it.
        groups(in: items, completed: false).sorted { $0.priority < $1.priority }
    }

    private var priority: (Int, Int) {
        if rows.contains(where: { $0.pending && !$0.queued }) { return (0, 0) }
        let waiting = rows.filter(\.queued).compactMap(\.queuePosition)
        if let place = waiting.min() { return (1, place) }
        return (2, 0)
    }

    var activeRows: [SavedEpisode] { rows.filter { $0.pending && !$0.queued } }

    func speedLabel(at now: Date, rate: (String) -> Double?) -> String? {
        TransferRate.summary(for: activeRows, at: now, rate: rate)
    }

    func transferTitle(at now: Date) -> String? {
        let active = activeRows
        guard !active.isEmpty else { return nil }
        let numbers = active.compactMap { VideoGroup.downloadEpisodeNumber($0.episode) }
        let names: String
        if numbers.count == active.count {
            names = "第 " + numbers.map { String($0) }.joined(separator: "、") + " 集"
        } else {
            names = active.map(\.episode.name).map { $0.isEmpty ? "正片" : $0 }.joined(separator: "、")
        }
        if active.allSatisfy({ $0.secondsWithoutData(at: now) >= 15 }) {
            return names + " · 等待数据"
        }
        return "正在下载 " + names
    }

    var remainingSummary: String? {
        let queued = rows.filter(\.queued).count
        let checking = rows.filter { $0.verifyOnly == true }.count
        let failed = rows.filter { $0.error != nil && $0.verifyOnly != true }.count
        var counts = [String]()
        if queued > 0 { counts.append("\(queued) 集排队") }
        if failed > 0 { counts.append("\(failed) 集失败") }
        if checking > 0 { counts.append("\(checking) 集待核验") }
        return counts.isEmpty ? nil : counts.joined(separator: " · ")
    }

    private static func groups(in items: [SavedEpisode], completed: Bool) -> [DownloadGroup] {
        // Identify the work using both pages. If its last numbered episode
        // finishes, a remaining named extra must still belong to the folder.
        let entries = items.map { row in
            (row: row, position: VideoGroup.downloadPosition(row.episode, of: row.video))
        }
        // A single numbered episode already belongs in its folder. Unnumbered
        // extras join that folder, but standalone films remain directly playable.
        let series = Set(entries.filter { $0.position.series }.compactMap { $0.position.work })
        var order = [String]()
        var buckets = [String: [(row: SavedEpisode, number: Int)]]()
        for entry in entries where (entry.row.path != nil) == completed {
            let key: String
            if let work = entry.position.work, series.contains(work) {
                key = "series:" + work
            } else {
                key = "item:" + entry.row.id
            }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append((entry.row, entry.position.order ?? Int.max))
        }
        return order.map { key in
            let sorted = buckets[key, default: []].sorted { lhs, rhs in
                if lhs.number != rhs.number { return lhs.number < rhs.number }
                return lhs.row.episode.name.localizedStandardCompare(rhs.row.episode.name) == .orderedAscending
            }
            return DownloadGroup(id: key, rows: sorted.map { $0.row }, isSeries: key.hasPrefix("series:"))
        }
    }
}

// A baseline is per running task. Never count existing files, resuming a
// suspended transfer, or the time in the background as instantaneous speed.
struct TransferRate {
    private var samples: [(Date, Int64)] = []

    mutating func sample(_ bytes: Int64, at now: Date) {
        guard bytes >= 0 else { return }
        if let previous = samples.last {
            if bytes < previous.1 || now.timeIntervalSince(previous.0) > 20 || now < previous.0 {
                samples.removeAll()
            } else if now.timeIntervalSince(previous.0) < 1 { return }
        }
        samples.append((now, bytes))
        samples.removeAll { now.timeIntervalSince($0.0) > 15 }
    }

    func bytesPerSecond(at now: Date) -> Double? {
        guard let first = samples.first, let last = samples.last,
              now.timeIntervalSince(last.0) < 15 else { return nil }
        let elapsed = last.0.timeIntervalSince(first.0)
        guard elapsed >= 2 else { return nil }
        return Double(last.1 - first.1) / elapsed
    }

    // Sum raw, current byte rates once before formatting. A missing sample
    // differs from a job with no recent writes. Never include old queue rates.
    static func summary(for rows: [SavedEpisode], at now: Date, rate: (String) -> Double?) -> String? {
        var any = false
        var measuring = false
        var total: Double = 0
        for row in rows where row.pending && !row.queued {
            any = true
            guard row.secondsWithoutData(at: now) < 15 else { continue }
            if let value = rate(row.id), value.isFinite, value > 0 {
                total += value
            } else {
                measuring = true
            }
        }
        guard any else { return nil }
        if total == 0 && measuring { return "测速中…" }
        return label(total)
    }

    static func label(_ rate: Double) -> String {
        if rate <= 0 { return "0 KB/s" }
        if rate < 1_000 { return "<1 KB/s" }
        if rate < 1_000_000 { return String(format: "%.0f KB/s", rate / 1_000) }
        return String(format: "%.1f MB/s", rate / 1_000_000)
    }
}

// Rows are stored newest first. Keep the two live transfers, then take the
// oldest waiting item. A stalled slot rotates to the back without cancellation.
struct TransferPlan {
    let running: [String]
    let waiting: [String]

    init(_ rows: [SavedEpisode], available: Set<String>, now: Date, preferred: String? = nil) {
        let eligible = rows.reversed().filter { $0.pending && (available.contains($0.id) || $0.awaitingStart == true) }
        let active = eligible.filter { !$0.queued }.sorted {
            let left = $0.receivedData == true ? $0.lastActivity : nil
            let right = $1.receivedData == true ? $1.lastActivity : nil
            return (left ?? .distantPast) > (right ?? .distantPast)
        }
        let waitingRows = eligible.filter(\.queued).sorted { ($0.queuePosition ?? 0) < ($1.queuePosition ?? 0) }
        let live = active.filter { !$0.isStalled(at: now) }
        let delayed = active.filter { $0.isStalled(at: now) }
        var order = (live + waitingRows + delayed).map(\.id)
        if let preferred, let index = order.firstIndex(of: preferred) {
            order.remove(at: index)
            order.insert(preferred, at: 0)
        }
        running = Array(order.prefix(2))
        waiting = Array(order.dropFirst(2))
    }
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
