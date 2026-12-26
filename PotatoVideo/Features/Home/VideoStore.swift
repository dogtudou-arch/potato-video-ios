import Combine
import Foundation

@MainActor
final class VideoStore: ObservableObject {
    @Published var query = ""
    private(set) var results: [Video] = [] {
        didSet { resultGroups = VideoGroup.group(results) }
    }
    @Published private(set) var resultGroups: [VideoGroup] = []
    @Published var showingResults = false
    @Published var isSearching = false
    @Published var searchMessage = "没有找到结果"

    private var searchTask: Task<Void, Never>?

    func rememberSource(_ video: Video, in group: VideoGroup) {
        group.remember(video)
        objectWillChange.send()
    }

    func clearSearch() {
        searchTask?.cancel()
        searchTask = nil
        results = []
        showingResults = false
        isSearching = false
    }

    func search(_ term: String) {
        let value = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { clearSearch(); return }
        searchTask?.cancel()
        query = value
        showingResults = true
        results = []
        isSearching = false
        guard UsageWindow.isActive() else {
            searchMessage = "网络不可用"
            return
        }
        searchMessage = "没有找到结果"
        isSearching = true
        searchTask = Task {
            let canUse = await DeviceManagement.shared.canUse()
            guard !Task.isCancelled else { return }
            guard canUse else {
                searchMessage = "此设备已被停用"
                isSearching = false
                return
            }
            var failed = 0
            await withTaskGroup(of: [Video]?.self) { group in
                for source in Source.all {
                    group.addTask { try? await VideoAPI.search(value, source: source) }
                }
                for await batch in group {
                    if Task.isCancelled { break }
                    if let batch {
                        results.append(contentsOf: batch)
                    } else {
                        failed += 1
                    }
                }
            }
            if !Task.isCancelled {
                searchMessage = failed == Source.all.count ? "所有片源请求失败，请检查网络或片源" : "没有找到结果"
                isSearching = false
            }
        }
    }
}
