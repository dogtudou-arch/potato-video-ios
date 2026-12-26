import Combine
import Foundation

@MainActor
final class VideoStore: ObservableObject {
    @Published var query = ""
    private(set) var results: [Video] = [] {
        didSet { resultGroups = VideoGroup.group(results) }
    }
    @Published private(set) var resultGroups: [VideoGroup] = []

    func rememberSource(_ video: Video, in group: VideoGroup) {
        group.remember(video)
        objectWillChange.send()
    }
    @Published var showingResults = false
    @Published var isSearching = false
    @Published var searchMessage = "没有找到结果"
    @Published var folders: [FavoriteFolder]

    private var searchTask: Task<Void, Never>?
    private static let foldersKey = "favorite_folders"

    init() {
        UserDefaults.standard.removeObject(forKey: "search_history")
        UserDefaults.standard.removeObject(forKey: "management_current_video")
        _ = OfflineLibrary.shared
        if let saved = UserDefaults.standard.data(forKey: Self.foldersKey),
           let decoded = try? JSONDecoder().decode([FavoriteFolder].self, from: saved) {
            folders = decoded
        } else {
            folders = []
        }
        _ = UsageWindow.isActive()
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

    @discardableResult
    func createFolder(_ name: String) -> UUID? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let folder = FavoriteFolder(id: UUID(), name: cleaned, videos: [])
        folders.append(folder)
        saveFolders()
        return folder.id
    }

    func deleteFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        saveFolders()
    }

    func clearFolders() {
        folders.removeAll()
        saveFolders()
    }

    func add(_ video: Video, to folderID: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folderID }),
              !folders[index].videos.contains(where: { VideoGroup.sameWork($0, video) }) else { return }
        folders[index].videos.append(video)
        saveFolders()
    }

    @discardableResult
    func addEpisodes(_ episodes: [Episode], of video: Video, to folderID: UUID) -> Bool {
        guard let index = folders.firstIndex(where: { $0.id == folderID }),
              folders[index].addEpisodes(episodes, of: video) else { return false }
        saveFolders()
        return true
    }

    func remove(_ video: Video, from folderID: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[index].removeVideo(video)
        saveFolders()
    }

    func contains(_ video: Video, in folderID: UUID) -> Bool {
        folders.first(where: { $0.id == folderID })?.videos.contains(where: { VideoGroup.sameWork($0, video) }) ?? false
    }

    private func saveFolders() {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        UserDefaults.standard.set(data, forKey: Self.foldersKey)
    }
}
