import SwiftUI
import AVFoundation

struct Watched: Identifiable, Codable {
    let video: Video
    let episode: Episode
    let seconds: Double
    let duration: Double
    var id: String { video.id }
    var finished: Bool { duration > 0 && seconds >= duration - min(5, duration * 0.05) }
    var status: String {
        if finished { return "已看完" }
        return String(format: "看到 %02d:%02d", Int(seconds)/60, Int(seconds)%60)
    }
}

@MainActor final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()
    private static let key = "local-watch-v1"
    @Published private(set) var recent: [Watched] = (try? JSONDecoder().decode([Watched].self,
        from: UserDefaults.standard.data(forKey: LocalLibrary.key) ?? Data())) ?? []
    func offset(_ video: Video, _ episode: Episode) -> Double {
        guard let last = recent.first(where: { $0.id == video.id }),
              last.episode.name == episode.name, !last.finished else { return 0 }
        return last.seconds
    }
    func save(_ video: Video, _ episode: Episode, _ seconds: Double, _ duration: Double) {
        let item = Watched(video: video, episode: episode, seconds: seconds, duration: duration)
        recent = [item] + recent.filter { $0.id != video.id }.prefix(99)
        persist()
    }
    func remove(_ id: String? = nil) {
        recent.removeAll { id == nil || $0.id == id }
        persist()
    }
    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(recent), forKey: Self.key)
    }
}

struct WatchHistory: View {
    @ObservedObject private var library = LocalLibrary.shared
    @State private var clear = false
    @State private var playing: Watched?
    var body: some View {
        List {
            if library.recent.isEmpty { Text("还没有观看记录").foregroundStyle(.secondary) }
            ForEach(library.recent) { item in
                HStack(spacing: 14) {
                    Button { playing = item } label: {
                        Image(systemName: "play.circle.fill").font(.title).foregroundStyle(MailStyle.green)
                    }.buttonStyle(.plain).accessibilityLabel("播放" + item.video.title)
                    NavigationLink(destination: DetailView(video: item.video, returnTitle: "返回观看历史")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.video.title).font(.headline)
                            Text(item.episode.name + " · " + item.status + " · " + item.video.source.name)
                                .font(.caption).foregroundStyle(.secondary)
                            if item.duration > 0 {
                                ProgressView(value: min(1, item.seconds / item.duration)).tint(MailStyle.green)
                            }
                        }
                    }
                }.padding(.vertical, 6).swipeActions {
                    Button("删除", role: .destructive) { library.remove(item.id) }
                }
            }
        }
        .navigationTitle("观看历史").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            Button("清空") { clear = true }.disabled(library.recent.isEmpty)
        }
        .confirmationDialog("清空本机观看历史？", isPresented: $clear) {
            Button("清空", role: .destructive) { library.remove() }
        }
        .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode) }
    }
}

struct SavedEpisode: Identifiable, Codable {
    var id = UUID().uuidString
    let video: Video
    let episode: Episode
    var path: String?
    var error: String?
    var progress: Double = 0
    var status: String {
        if path != nil { return "已下载" }
        if let error { return error }
        return progress > 0 ? "下载中 \(Int(progress * 100))%" : "等待下载"
    }
    var file: URL? {
        guard let path, path.hasPrefix("Library/") || path.hasPrefix("Documents/"),
              !path.split(separator: "/").contains("..") else { return nil }
        let url = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

// Both download delegates run on the main queue. Keep system-managed HLS assets in place.
final class OfflineLibrary: NSObject, ObservableObject, AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    static let shared = OfflineLibrary()
    private static let key = "local-downloads-v1"
    @Published private(set) var items = [SavedEpisode]()
    private var tasks = [String: URLSessionTask]()
    private lazy var hls = AVAssetDownloadURLSession(configuration: .background(withIdentifier: "potato.hls.v1"),
        assetDownloadDelegate: self, delegateQueue: .main)
    private lazy var direct = URLSession(configuration: .background(withIdentifier: "potato.media.v1"),
        delegate: self, delegateQueue: .main)
    private override init() {
        super.init()
        items = (try? JSONDecoder().decode([SavedEpisode].self,
            from: UserDefaults.standard.data(forKey: Self.key) ?? Data())) ?? []
        for i in items.indices where items[i].path != nil && items[i].file == nil {
            items[i].path = nil
            items[i].error = "文件已失效"
        }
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
                        self.fail(id, "下载中断")
                    }
                }
            }
        }
    }
    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: Self.key)
    }
    func item(_ video: Video, _ ep: Episode) -> SavedEpisode? {
        items.first { $0.video.id == video.id && $0.episode.name == ep.name }
    }
    func file(for video: Video, _ ep: Episode) -> URL? { item(video, ep)?.file }
    @MainActor func enqueue(_ video: Video, _ ep: Episode) async {
        guard UsageWindow.isActive(), await DeviceManagement.shared.canUse() else { return }
        if let old = item(video, ep) {
            guard old.error != nil || (old.path != nil && old.file == nil) else { return }
            remove(old)
        }
        let row = SavedEpisode(video: video, episode: ep)
        items.insert(row, at: 0)
        let task: URLSessionTask?
        if ep.isPlaylist {
            task = hls.makeAssetDownloadTask(asset: AVURLAsset(url: ep.url),
                assetTitle: video.title + " " + ep.name, assetArtworkData: nil, options: nil)
        } else {
            task = direct.downloadTask(with: ep.url)
        }
        guard let task else { fail(row.id, "片源不支持下载"); return }
        task.taskDescription = row.id
        tasks[row.id] = task
        persist()
        task.resume()
    }
    func remove(_ row: SavedEpisode) {
        tasks.removeValue(forKey: row.id)?.cancel()
        if let file = row.file {
            do { try FileManager.default.removeItem(at: file) } catch { return }
        }
        items.removeAll { $0.id == row.id }
        persist()
    }
    private func fail(_ id: String, _ message: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].path == nil else { return }
        items[i].error = message
        persist()
    }
    private func finish(_ task: URLSessionTask, _ url: URL) {
        let base = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"
        let resolved = url.resolvingSymlinksInPath().path
        guard let i = items.firstIndex(where: { $0.id == task.taskDescription }) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard resolved.hasPrefix(base) else { fail(items[i].id, "文件保存失败"); return }
        items[i].error = nil
        items[i].path = String(resolved.dropFirst(base.count))
        items[i].progress = 1
        persist()
    }
    private func update(_ task: URLSessionTask, _ fraction: Double) {
        guard fraction.isFinite, let i = items.firstIndex(where: { $0.id == task.taskDescription }),
              fraction - items[i].progress >= 0.01 else { return }
        items[i].progress = min(fraction, 0.99)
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
            let fm = FileManager.default
            var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true).appendingPathComponent("Offline")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var attr = URLResourceValues()
            attr.isExcludedFromBackup = true
            try dir.setResourceValues(attr)
            let ext = task.originalRequest?.url?.pathExtension.lowercased() ?? ""
            let file = dir.appendingPathComponent(uuid.uuidString).appendingPathExtension(["m4v","mov"].contains(ext) ? ext : "mp4")
            try fm.moveItem(at: location, to: file)
            finish(task, file)
        } catch { fail(id, "文件保存失败") }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        tasks.removeValue(forKey: id)
        fail(id, error?.localizedDescription ?? "片源不支持下载")
    }
}

private extension Episode {
    var isPlaylist: Bool { url.absoluteString.lowercased().contains(".m3u8") }
}

struct DownloadPicker: View {
    let video: Video
    let episodes: [Episode]
    @ObservedObject private var downloads = OfflineLibrary.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(episodes) { ep in
                let item = downloads.item(video, ep)
                Button { Task { await downloads.enqueue(video, ep) } } label: {
                    HStack {
                        Text(ep.name).foregroundStyle(.primary)
                        Spacer()
                        Text(item?.error != nil ? "重试" : item?.status ?? "下载").font(.subheadline)
                    }
                }.disabled(item != nil && item?.error == nil)
            }
            .navigationTitle("下载选集").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }.tint(MailStyle.green)
    }
}

struct DownloadList: View {
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var playing: SavedEpisode?
    @State private var deleting: SavedEpisode?
    var body: some View {
        List {
            if downloads.items.isEmpty {
                Text("暂无下载，可在影片详情页点击「下载选集」").foregroundStyle(.secondary)
            }
            ForEach(downloads.items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.video.title).font(.headline)
                    Text(item.episode.name + " · " + item.status).font(.subheadline).foregroundStyle(.secondary)
                    if item.error == nil && item.path == nil { ProgressView(value: item.progress) }
                    HStack {
                        if item.file != nil {
                            Button("播放") { playing = item }
                        } else if item.error != nil || item.path != nil {
                            Button("重试") { Task { await downloads.enqueue(item.video, item.episode) } }
                        }
                        Spacer()
                        Button(item.error == nil && item.path == nil ? "取消下载" : "删除", role: .destructive) {
                            deleting = item
                        }
                    }.buttonStyle(.borderless)
                }.padding(.vertical, 6)
            }
        }
        .navigationTitle("下载管理").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).tint(MailStyle.green)
        .alert("移除这项下载？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("移除", role: .destructive) { downloads.remove(item) }
            Button("返回", role: .cancel) {}
        } message: { item in Text(item.video.title + " · " + item.episode.name) }
        .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode) }
    }
}
