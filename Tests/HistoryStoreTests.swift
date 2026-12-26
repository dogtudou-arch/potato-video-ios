import Foundation

@main
struct HistoryStoreTests {
    private struct OriginalRow: Encodable {
        let video: Video
        let episode: Episode
        let seconds: Double
        let duration: Double
    }

    @MainActor static func main() throws {
        let suite = "potato.history.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func video(_ index: Int, source: Int = 0) -> Video {
            Video(source: Source.all[source], vodID: String(index), title: "测试剧\(index)",
                  year: "2026", remarks: "", version: "")
        }
        let first = Episode(name: "第1集", url: URL(fileURLWithPath: "/test/1"))
        let alternate = Episode(name: "EP01", url: URL(fileURLWithPath: "/test/alternate"))
        let second = Episode(name: "第2集", url: URL(fileURLWithPath: "/test/2"))
        let legacy = (0..<100).map { OriginalRow(video: video($0), episode: first, seconds: 8.25, duration: 80) }
        defaults.set(try JSONEncoder().encode(legacy), forKey: "local-watch-v1")
        let store = LocalLibrary(defaults: defaults)
        precondition(store.recent.count == 100 && store.offset(video(0), first) == 8.25)
        store.save(video(0, source: 1), second, 25, 80)
        store.save(video(100), first, 5, 80)
        let restored = LocalLibrary(defaults: defaults)
        precondition(restored.recent.count == 100 && restored.recent.first?.id == video(100).id)
        precondition(restored.offset(video(99), first) == 0)
        precondition(restored.offset(video(0, source: 1), alternate) == 8.25)
        precondition(restored.offset(video(0), second) == 25)
        restored.save(video(0), alternate, 80, 80)
        precondition(restored.offset(video(0), first) == 0 && restored.offset(video(0), second) == 25)
        restored.remove(video(0).id)
        let remaining = LocalLibrary(defaults: defaults)
        precondition(remaining.offset(video(0), second) == 0 && remaining.recent.count == 99)
        remaining.remove()
        precondition(LocalLibrary(defaults: defaults).recent.isEmpty)
        print("Local history store passed: legacy data, source changes, resume, completion, limit and deletion")
    }
}
