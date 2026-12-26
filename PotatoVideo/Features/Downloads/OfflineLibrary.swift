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
    private lazy var hls = AVAssetDownloadURLSession(configuration: .background(withIdentifier: "potato.hls.v1"),
        assetDownloadDelegate: self, delegateQueue: .main)
    private lazy var direct = URLSession(configuration: .background(withIdentifier: "potato.media.v1"),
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
                        self.tasks[id] = task
                    }
                    for id in pending where self.tasks[id] == nil {
                        if !self.reconcile(id) { self.fail(id, "下载中断") }
                    }
                }
            }
        }
    }

    private func persist() { storage.save(items) }

    func item(_ video: Video, _ ep: Episode) -> SavedEpisode? {
        items.first { $0.video.id == video.id && $0.episode.name == ep.name }
    }
    func file(for video: Video, _ ep: Episode) -> URL? { item(video, ep)?.file }

    @MainActor func enqueue(_ video: Video, _ ep: Episode) async {
        guard UsageWindow.isActive(), await DeviceManagement.shared.canUse() else { return }
        if let old = item(video, ep) {
            guard old.error != nil || (old.path != nil && old.file == nil) else { return }
            if reconcile(old.id) { return }
            if old.verifyOnly == true {
                fileError = "还没有识别到完整的本机文件，未重新下载。请稍后再检查。"
                return
            }
            remove(old)
            guard item(video, ep) == nil else { return }
        }
        let row = SavedEpisode(video: video, episode: ep)
        items.insert(row, at: 0)
        let task: URLSessionTask?
        if ep.isPlaylist {
            if reconcile(row.id) { return }
            let config = AVAssetDownloadConfiguration(asset: AVURLAsset(url: ep.url), title: video.title + " " + ep.name)
            task = hls.makeAssetDownloadTask(downloadConfiguration: config)
        } else {
            task = direct.downloadTask(with: ep.url)
        }
        guard let task else { fail(row.id, "片源不支持下载"); return }
        task.taskDescription = row.id
        tasks[row.id] = task
        persist()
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
        guard let current = items.first(where: { $0.id == row.id }) else { return }
        tasks.removeValue(forKey: row.id)?.cancel()
        do {
            try storage.deleteFiles([current.path].compactMap { $0 } + (current.copies ?? []), owner: current.id, rows: items)
        } catch { fileError = "无法移除文件，请稍后再试。"; return }
        items.removeAll { $0.id == row.id }
        persist()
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

    private func update(_ task: URLSessionTask, _ fraction: Double) {
        guard fraction.isFinite, let i = items.firstIndex(where: { $0.id == task.taskDescription }),
              fraction - items[i].progress >= 0.01 else { return }
        items[i].progress = min(fraction, 0.99)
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
        if expected.duration.seconds > 0 { update(assetDownloadTask, seconds / expected.duration.seconds) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        if expected > 0 { update(downloadTask, Double(total)/Double(expected)) }
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = task.taskDescription, let uuid = UUID(uuidString: id),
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
        fail(id, error?.localizedDescription ?? "未收到有效视频文件")
    }
}

private extension Episode {
    var isPlaylist: Bool { url.absoluteString.lowercased().contains(".m3u8") }
}
