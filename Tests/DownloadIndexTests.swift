import Foundation

@main
struct DownloadIndexTests {
    private struct OriginalRow: Encodable {
        let id: String
        let video: Video
        let episode: Episode
        let path: String
        let progress: Double
    }

    static func main() throws {
        let fm = FileManager.default
        let suite = "potato.download.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let media = LocalMedia(home: root)
        let index = DownloadIndex(defaults: defaults, media: media)
        let video = Video(source: Source.all[0], vodID: "test", title: "示例",
                          year: "2026", remarks: "", version: "")
        let episode = Episode(name: "第1集", url: URL(string: "https://example.invalid/episode.m3u8")!)
        let playlist = episode.url.absoluteString
        let folder = "Library/com.apple.UserManagedAssets.fixture/"
        func package(_ name: String, complete: String) throws -> String {
            let path = folder + name + ".movpkg"
            let directory = root.appendingPathComponent(path, isDirectory: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let xml = """
            <Package>
                <MasterPlaylist><NetworkURL>\(playlist)</NetworkURL></MasterPlaylist>
                <Stream><Complete>YES</Complete></Stream>
                <Stream><Complete>\(complete)</Complete></Stream>
            </Package>
            """
            try Data(xml.utf8).write(to: directory.appendingPathComponent("boot.xml"))
            return path
        }
        let complete = try package("ready", complete: "YES")
        _ = try package("partial", complete: "NO")
        precondition(media.completedPackages()[playlist] == [complete])
        precondition(media.file("Library/../" + complete) == nil)
        precondition(media.relative(root.appendingPathComponent("tmp/sample.mp4")) == nil)

        let legacy = OriginalRow(id: "a", video: video, episode: episode, path: complete, progress: 1)
        defaults.set(try JSONEncoder().encode([legacy]), forKey: "local-downloads-v1")
        var rows = index.load()
        precondition(rows.count == 1 && rows[0].path == complete && rows[0].status == "已下载")
        rows[0].verifyOnly = true
        rows[0].copies = [complete]
        var other = SavedEpisode(video: video, episode: episode)
        other.pendingPath = complete
        rows.append(other)
        index.save(rows)
        let restored = DownloadIndex(defaults: defaults, media: media).load()
        precondition(restored.count == 2 && restored[0].verifyOnly == true)
        precondition(restored[0].copies == [complete] && restored[1].pendingPath == complete)
        try index.deleteFiles([complete], owner: legacy.id, rows: restored)
        precondition(media.file(complete) != nil)
        try index.deleteFiles([complete], owner: legacy.id, rows: [restored[0]])
        let missing = index.load()[0]
        precondition(missing.path == nil && missing.error == "文件已失效")
        print("Download index passed: local paths, completed HLS, legacy data, shared files and missing files")
    }
}
