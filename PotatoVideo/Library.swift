import SwiftUI
import AVFoundation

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

@MainActor final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()
    private static let key = "local-watch-v1"
    @Published private(set) var recent: [Watched] = (try? JSONDecoder().decode([Watched].self,
        from: UserDefaults.standard.data(forKey: LocalLibrary.key) ?? Data())) ?? []
    private func lastWatched(_ video: Video) -> Watched? {
        recent.first { $0.video.id == video.id || VideoGroup.sameWork($0.video, video) }
    }
    func offset(_ video: Video, _ episode: Episode) -> Double {
        lastWatched(video)?.position(for: episode) ?? 0
    }
    func save(_ video: Video, _ episode: Episode, _ seconds: Double, _ duration: Double) {
        var item = Watched(video: video, episode: episode, seconds: seconds, duration: duration)
        item.carryPositions(from: lastWatched(video))
        recent = [item] + recent.filter { $0.id != video.id && !VideoGroup.sameWork($0.video, video) }.prefix(99)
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
    var file: URL? { LocalMedia.file(path) }
}

// Legacy builds could miss AVFoundation's completion location. Only inspect local
// package metadata to reunite an existing download with its exact playlist URL.
private final class LocalPlaylistManifest: NSObject, XMLParserDelegate {
    private var elements = [String]()
    private var value = ""
    private var playlist = ""
    private var states = [Bool]()
    static func completedURL(in package: URL) -> String? {
        let boot = package.appendingPathComponent("boot.xml")
        guard let size = try? boot.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024,
              let xml = try? Data(contentsOf: boot) else { return nil }
        let decoder = LocalPlaylistManifest()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = decoder
        guard parser.parse(), !decoder.playlist.isEmpty,
              !decoder.states.isEmpty, decoder.states.allSatisfy({ $0 }) else { return nil }
        return decoder.playlist
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        elements.append(name)
        value = ""
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { value += text }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { value += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let field = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if elements.suffix(2).elementsEqual(["MasterPlaylist","NetworkURL"]) { playlist = field }
        if elements.suffix(2).elementsEqual(["Stream","Complete"]) { states.append(field == "YES") }
        _ = elements.popLast()
        value = ""
    }
}

private enum LocalMedia {
    private static let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).resolvingSymlinksInPath()
    static func relative(_ location: URL) -> String? {
        let path = location.resolvingSymlinksInPath().path
        let base = home.path + "/"
        guard location.isFileURL, path.hasPrefix(base) else { return nil }
        let value = String(path.dropFirst(base.count))
        guard value.hasPrefix("Library/") || value.hasPrefix("Documents/") else { return nil }
        return value
    }
    static func file(_ path: String?) -> URL? {
        guard let path, !path.split(separator: "/").contains("..") else { return nil }
        let url = home.appendingPathComponent(path)
        guard relative(url) == path, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    static func completedPackages() -> [String: [String]] {
        let fm = FileManager.default
        let root = home.appendingPathComponent("Library", isDirectory: true)
        var index = [String: [String]]()
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("com.apple.UserManagedAssets") {
            let packages = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for pkg in packages where pkg.pathExtension == "movpkg" {
                guard let relative = relative(pkg),
                      let key = LocalPlaylistManifest.completedURL(in: pkg) else { continue }
                index[key, default: []].append(relative)
            }
        }
        return index
    }
}

// Both download delegates run on the main queue. Keep system-managed HLS assets in place.
final class OfflineLibrary: NSObject, ObservableObject, AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    static let shared = OfflineLibrary()
    private static let key = "local-downloads-v1"
    @Published private(set) var items = [SavedEpisode]()
    @Published var fileError: String?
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
        restoreExisting()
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
        var paths = ([item.path] + (item.copies ?? []).map { Optional($0) }).compactMap { LocalMedia.file($0) }.compactMap(LocalMedia.relative)
        if let pending = item.pendingPath, let file = LocalMedia.file(pending),
           AVURLAsset(url: file).assetCache?.isPlayableOffline == true { paths.append(pending) }
        let matches = (index ?? LocalMedia.completedPackages())[item.episode.url.absoluteString] ?? []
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
        let index = LocalMedia.completedPackages()
        for id in ids { reconcile(id, using: index) }
    }

    private func deleteFiles(_ paths: [String], owner: String) throws {
        let reserved = Set(items.filter { $0.id != owner }.flatMap { [$0.path, $0.pendingPath].compactMap { $0 } + ($0.copies ?? []) })
        for path in Set(paths).subtracting(reserved) {
            guard let url = LocalMedia.file(path),
                  (url.pathExtension == "movpkg" && path.hasPrefix("Library/")) ||
                  (path.hasPrefix("Library/Application Support/Offline/") && url.deletingPathExtension().lastPathComponent == owner) else { continue }
            try FileManager.default.removeItem(at: url)
        }
    }
    func removeCopies(_ row: SavedEpisode) {
        guard let i = items.firstIndex(where: { $0.id == row.id }),
              let keep = items[i].path, items[i].file != nil else { return }
        do {
            try deleteFiles((items[i].copies ?? []).filter { $0 != keep }, owner: row.id)
            items[i].copies = nil
            persist()
        } catch { fileError = "清理失败，已保留主文件。" }
    }
    func remove(_ row: SavedEpisode) {
        guard let current = items.first(where: { $0.id == row.id }) else { return }
        tasks.removeValue(forKey: row.id)?.cancel()
        do {
            try deleteFiles([current.path].compactMap { $0 } + (current.copies ?? []), owner: current.id)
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
              let path = LocalMedia.relative(url), LocalMedia.file(path) != nil else { return }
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
    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let i = items.firstIndex(where: { $0.id == assetDownloadTask.taskDescription }),
              items[i].path == nil else { return }
        items[i].pendingPath = LocalMedia.relative(location)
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
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].file == nil else { return }
        if items[i].episode.isPlaylist {
            if error == nil, let local = LocalMedia.file(items[i].pendingPath) {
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
                        Text(item?.verifyOnly == true && item?.path == nil ? "检查本机" : item?.error != nil ? "重试" : item?.status ?? "下载").font(.subheadline)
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
    @State private var cleanup: SavedEpisode?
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
                            Button(item.verifyOnly == true ? "检查本机" : "重试") { Task { await downloads.enqueue(item.video, item.episode) } }
                        }
                        Spacer()
                        Button(item.error == nil && item.path == nil ? "取消下载" : "删除", role: .destructive) {
                            deleting = item
                        }
                    }.buttonStyle(.borderless)
                    if let copies = item.copies, !copies.isEmpty, item.file != nil {
                        Button("清理重复副本（\(copies.count)）") { cleanup = item }.buttonStyle(.borderless)
                            .font(.subheadline)
                    }
                }.padding(.vertical, 6)
            }
        }
        .navigationTitle("下载管理").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).tint(MailStyle.green)
        .onAppear { downloads.restoreExisting() }
        .alert("清理重复副本？", isPresented: Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } }), presenting: cleanup) { item in
            Button("仅清理重复副本", role: .destructive) { downloads.removeCopies(item) }
            Button("取消", role: .cancel) { }
        } message: { _ in Text("保留当前播放用的主文件，只移除同一集的重复文件。建议先确认可以离线播放。") }
        .alert("下载管理", isPresented: Binding(get: { downloads.fileError != nil }, set: { if !$0 { downloads.fileError = nil } })) {
            Button("好") { downloads.fileError = nil }
        } message: { Text(downloads.fileError ?? "") }
        .alert("移除这项下载？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("移除", role: .destructive) { downloads.remove(item) }
            Button("返回", role: .cancel) {}
        } message: { item in Text(item.video.title + " · " + item.episode.name + ((item.copies ?? []).isEmpty ? "" : "（含全部副本）")) }
        .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode, download: row) }
    }
}
