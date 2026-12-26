import AVFoundation
import Combine
import Foundation

// Both download delegates run on the main queue. Keep system-managed HLS assets in place.
final class OfflineLibrary: NSObject, ObservableObject {
    static let shared = OfflineLibrary()
    private let storage = DownloadIndex()
    private var media: LocalMedia { storage.media }
    @Published private(set) var items = [SavedEpisode]()
    @Published var fileError: String?
    private var tasks = [String: URLSessionTask]()
    private static func configuration(_ id: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: id)
        configuration.isDiscretionary = false
        return configuration
    }

    private lazy var hls = AVAssetDownloadURLSession(configuration: OfflineLibrary.configuration("potato.hls.v1"),
        assetDownloadDelegate: self, delegateQueue: .main)
    private lazy var direct = URLSession(configuration: OfflineLibrary.configuration("potato.media.v1"),
        delegate: self, delegateQueue: .main)

    private override init() {
        super.init()
        items = storage.load()
        restoreExisting()
        reconnectTasks()
    }

    // Background sessions survive app relaunch. Match callbacks by the
    // persisted task description before flagging missing tasks for retry.
    private func reconnectTasks() {
        for session: URLSession in [hls, direct] {
            let pending = items.filter { $0.path == nil && $0.error == nil && ($0.episode.isPlaylist == (session === hls)) }.map(\.id)
            session.getAllTasks { active in
                DispatchQueue.main.async {
                    for task in active {
                        guard let id = task.taskDescription, self.items.contains(where: { $0.id == id }) else {
                            task.cancel()
                            continue
                        }
                        guard task.state == .running || task.state == .suspended,
                              let i = self.items.firstIndex(where: { $0.id == id }),
                              self.items[i].error == nil, self.items[i].path == nil,
                              self.items[i].verifyOnly != true else { continue }
                        self.tasks[id] = task
                        if self.items[i].lastActivity == nil { self.items[i].lastActivity = Date() }
                        if task.state == .suspended { task.resume() }
                    }
                    let lost = pending.filter { self.tasks[$0] == nil }
                    let packages = !lost.isEmpty && session === self.hls ? self.media.completedPackages() : [:]
                    for id in lost {
                        if !self.reconcile(id, using: packages) { self.fail(id, "下载中断") }
                    }
                }
            }
        }
    }

    private func persist() { storage.save(items) }

    func states(for video: Video) -> [String: DownloadEpisodeState] {
        storage.states(for: video, in: items)
    }

    // Switching sources should still play the chosen provider. Only download
    // deduplication spans providers, never the player's offline queue.
    func file(for video: Video, _ ep: Episode) -> URL? {
        let key = VideoGroup.bookmarkKey(ep)
        for row in items where row.video.id == video.id && row.path != nil {
            if VideoGroup.bookmarkKey(row.episode) == key, let file = row.file { return file }
        }
        return nil
    }

    @MainActor @discardableResult
    func enqueue(_ video: Video, _ ep: Episode) async -> Bool {
        let result = await enqueue(video, episodes: [ep])
        return result.added > 0
    }

    // One permission check and one local package scan for the whole selection.
    // Read current rows only after suspension so overlapping taps cannot queue duplicates.
    @MainActor func enqueue(_ video: Video, episodes: [Episode]) async -> (added: Int, failed: Int) {
        guard !episodes.isEmpty, UsageWindow.isActive(), await DeviceManagement.shared.canUse() else {
            return (0, episodes.count)
        }
        let packages = await packageIndex(for: episodes)
        let existing = states(for: video)
        var seen = Set<String>()
        var pending = [URLSessionTask]()
        var added = 0
        var failed = 0
        for ep in episodes {
            let key = VideoGroup.bookmarkKey(ep)
            guard seen.insert(key).inserted else { continue }
            if let state = existing[key] {
                let old = state.row
                switch state.kind {
                case .saved, .queued: continue
                case .verify:
                    if !reconcile(old.id, using: packages) {
                        fileError = "还没有识别到完整的本机文件，未重新下载。请稍后再检查。"
                        failed += 1
                    }
                    continue
                case .retry:
                    if reconcile(old.id, using: packages) { continue }
                    if old.video.id == video.id {
                        remove(old)
                        guard !items.contains(where: { $0.id == old.id }) else {
                            failed += 1
                            continue
                        }
                    }
                }
            }
            let row = SavedEpisode(video: video, episode: ep, lastActivity: Date())
            items.insert(row, at: 0)
            if ep.isPlaylist && reconcile(row.id, using: packages) { continue }
            guard let task = prepareTask(for: row) else {
                fail(row.id, "片源不支持下载")
                failed += 1
                continue
            }
            pending.append(task)
            added += 1
            if added == 1 || pending.count >= 6 { startPending(&pending) }
        }
        startPending(&pending)
        return (added, failed)
    }

    private func packageIndex(for episodes: [Episode]) async -> [String: [String]] {
        guard episodes.contains(where: { $0.isPlaylist }) else { return [:] }
        let media = storage.media
        return await Task.detached(priority: .userInitiated) { media.completedPackages() }.value
    }

    // Start the first transfer immediately. Persist each batch before letting
    // the background session run it so relaunch always has the matching IDs.
    private func startPending(_ pending: inout [URLSessionTask]) {
        guard !pending.isEmpty else { return }
        persist()
        for task in pending { task.resume() }
        pending.removeAll(keepingCapacity: true)
    }

    private func prepareTask(for row: SavedEpisode) -> URLSessionTask? {
        let ep = row.episode
        let task: URLSessionTask?
        if ep.isPlaylist {
            let config = AVAssetDownloadConfiguration(asset: AVURLAsset(url: ep.url), title: row.video.title + " " + ep.name)
            task = hls.makeAssetDownloadTask(downloadConfiguration: config)
        } else {
            task = direct.downloadTask(with: ep.url)
        }
        guard let task else { return nil }
        task.taskDescription = row.id
        if tasks.count < 2 { task.priority = URLSessionTask.highPriority }
        tasks[row.id] = task
        return task
    }

    func retryCandidates(ids: Set<String>) -> [SavedEpisode] {
        storage.retryCandidates(ids: ids, from: items).filter { tasks[$0.id] == nil }
    }

    @MainActor func retry(ids: Set<String>) async -> Bool {
        guard !ids.isEmpty, UsageWindow.isActive(), await DeviceManagement.shared.canUse() else { return false }
        // Authorization can suspend. Re-read the selected rows and scan the
        // system HLS library only once, even for a full season of retries.
        let selected = retryCandidates(ids: ids)
        var updates = [String: [Episode]]()
        for item in selected where item.needsNewAddress && updates[item.video.id] == nil {
            updates[item.video.id] = (try? await VideoAPI.episodes(for: item.video)) ?? []
        }
        let packages = await packageIndex(for: selected.map(\.episode) + updates.values.flatMap { $0 })
        let candidates = retryCandidates(ids: ids)
        var prepared = [URLSessionTask]()
        var started = false
        for old in candidates {
            guard let i = items.firstIndex(where: { $0.id == old.id }),
                  !reconcile(old.id, using: packages) else { continue }
            // Keep the position, but give callbacks from the old task no
            // way to overwrite the new transfer's progress or completion.
            let ep = old.refreshedEpisode(in: updates[old.video.id] ?? [])
            let row = SavedEpisode(video: old.video, episode: ep, lastActivity: Date())
            if ep.url != old.episode.url, packages[ep.url.absoluteString] != nil {
                items[i] = row
                if reconcile(row.id, using: packages) { continue }
                items[i] = old
            }
            guard let task = prepareTask(for: row) else {
                items[i].error = "片源不支持下载"
                continue
            }
            do {
                try storage.deleteFiles([old.pendingPath].compactMap { $0 } + (old.copies ?? []),
                                        owner: old.id, rows: items)
            } catch {
                tasks.removeValue(forKey: row.id)?.cancel()
                items[i].error = "未能清理之前的下载，请稍后重试"
                continue
            }
            items[i] = row
            prepared.append(task)
            if !started || prepared.count >= 6 {
                startPending(&prepared)
                started = true
            }
        }
        if prepared.isEmpty { persist() } else { startPending(&prepared) }
        return true
    }

    // The system may still be retrying a task. Recheck the original ID and
    // its activity after fetching the playlist, before replacing anything.
    @MainActor func reconnect(_ selected: SavedEpisode) async {
        guard selected.isStalled(at: Date()), UsageWindow.isActive(),
              await DeviceManagement.shared.canUse() else { return }
        let list = (try? await VideoAPI.episodes(for: selected.video)) ?? []
        let episode = selected.refreshedEpisode(in: list)
        let packages = await packageIndex(for: [selected.episode, episode])
        refreshProgress()
        guard let i = items.firstIndex(where: { $0.id == selected.id }),
              items[i].isStalled(at: Date()), items[i].lastActivity == selected.lastActivity,
              let old = tasks[selected.id], old.state == .running || old.state == .suspended,
              !reconcile(selected.id, using: packages) else { return }
        let replacement = SavedEpisode(video: selected.video, episode: episode, lastActivity: Date())
        // A refreshed URL can point to an already finished local package.
        if let path = packages[episode.url.absoluteString]?.first(where: { media.file($0) != nil }) {
            var saved = replacement
            saved.path = path
            saved.progress = 1
            items[i] = saved
            persist()
            tasks.removeValue(forKey: selected.id)?.cancel()
            return
        }
        guard let task = prepareTask(for: replacement) else {
            fileError = "暂时无法重新连接，已保留原下载任务。"
            return
        }
        items[i] = replacement
        persist()
        tasks.removeValue(forKey: selected.id)?.cancel()
        task.priority = URLSessionTask.highPriority
        task.resume()
    }

    @discardableResult
    func reconcile(_ id: String, using index: [String: [String]]? = nil) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].episode.isPlaylist else { return false }
        let item = items[i]
        if item.file != nil { return true }
        let candidates = [item.path].compactMap { $0 } + (item.copies ?? [])
        var paths = candidates.compactMap { media.file($0) }.compactMap(media.relative)
        if let pending = item.pendingPath, let file = media.file(pending),
           AVURLAsset(url: file).assetCache?.isPlayableOffline == true { paths.append(pending) }
        let matches = (index ?? media.completedPackages())[item.episode.url.absoluteString] ?? []
        for path in matches.sorted() where !paths.contains(path) { paths.append(path) }
        guard let first = paths.first else { return false }
        items[i].path = first
        items[i].copies = Array(paths.dropFirst())
        items[i].pendingPath = nil
        items[i].error = nil
        items[i].progress = 1
        persist()
        return true
    }

    func restoreExisting() {
        let ids = items.filter { $0.episode.isPlaylist && $0.file == nil && tasks[$0.id] == nil }.map(\.id)
        if ids.isEmpty { return }
        let index = media.completedPackages()
        for id in ids { reconcile(id, using: index) }
    }

    func removeCopies(_ row: SavedEpisode) {
        guard let i = items.firstIndex(where: { $0.id == row.id }),
              let keep = items[i].path, items[i].file != nil else { return }
        do {
            try storage.deleteFiles((items[i].copies ?? []).filter { $0 != keep }, owner: row.id, rows: items)
            items[i].copies = nil
            persist()
        } catch { fileError = "清理失败，已保留主文件。" }
    }

    func remove(_ row: SavedEpisode) {
        remove(ids: [row.id])
    }

    @discardableResult
    func remove(ids: Set<String>) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        for id in ids { tasks.removeValue(forKey: id)?.cancel() }
        let deletion = storage.removing(ids: ids, from: items)
        items = deletion.remaining
        persist()
        if !deletion.failed.isEmpty {
            fileError = "有 \(deletion.failed.count) 项未能删除，已保留记录，请稍后重试。"
        }
        return deletion.failed
    }

    private func fail(_ id: String, _ message: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].file == nil else { return }
        items[i].error = message
        persist()
    }

    private func finish(_ task: URLSessionTask, _ url: URL) {
        guard let i = items.firstIndex(where: { $0.id == task.taskDescription }),
              let path = media.relative(url), media.file(path) != nil else { return }
        items[i].error = nil
        items[i].pendingPath = nil
        items[i].path = path
        items[i].progress = 1
        persist()
    }

    private func update(_ task: URLSessionTask, _ fraction: Double?) {
        guard let i = items.firstIndex(where: { $0.id == task.taskDescription }) else { return }
        var row = items[i]
        if row.recordTransfer(fraction, at: Date()) { items[i] = row }
    }

    // A restored AVAssetDownloadTask can report Progress before the next
    // time-range delegate event. Identical samples are not new data.
    func refreshProgress() {
        for task in tasks.values where task.state == .running {
            guard let i = items.firstIndex(where: { $0.id == task.taskDescription }) else { continue }
            let fraction = task.progress.fractionCompleted
            if fraction.isFinite, fraction > items[i].progress, items[i].progress < 0.99 {
                update(task, fraction)
            }
        }
    }
}

extension OfflineLibrary: AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let i = items.firstIndex(where: { $0.id == assetDownloadTask.taskDescription }),
              items[i].path == nil else { return }
        items[i].pendingPath = media.relative(location)
        persist()
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        finish(assetDownloadTask, location)
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange,
                    totalTimeRangesLoaded ranges: [NSValue], timeRangeExpectedToLoad expected: CMTimeRange) {
        let seconds = ranges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let duration = expected.duration.seconds
        guard seconds > 0 || timeRange.duration.seconds > 0 else { return }
        let loaded = seconds > 0 ? seconds : timeRange.duration.seconds
        update(assetDownloadTask, duration.isFinite && duration > 0 ? loaded / duration : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard total > 0 || bytesWritten > 0 else { return }
        update(downloadTask, expected > 0 ? Double(total) / Double(expected) : nil)
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = task.taskDescription, items.contains(where: { $0.id == id }),
              let uuid = UUID(uuidString: id),
              let response = task.response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              !(response.mimeType ?? "").hasPrefix("text/"), response.mimeType != "application/json" else { return }
        do {
            let file = try media.storeDirect(location, id: uuid, originalURL: task.originalRequest?.url)
            finish(task, file)
        } catch { fail(id, "文件保存失败") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        tasks.removeValue(forKey: id)
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].file == nil else { return }
        if items[i].episode.isPlaylist {
            if error == nil, let local = media.file(items[i].pendingPath) {
                finish(task, local)
                return
            }
            if reconcile(id) { return }
            if error == nil {
                items[i].verifyOnly = true
                fail(id, "传输已完成，待识别本机文件")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.reconcile(id) }
                return
            }
        }
        if let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            fail(id, "片源请求失败（HTTP \(status)），可重试或换源")
        } else {
            fail(id, error?.localizedDescription ?? "未收到有效视频文件")
        }
    }
}

private extension Episode {
    var isPlaylist: Bool { url.absoluteString.lowercased().contains(".m3u8") }
}
