import Combine
import Foundation

struct FavoriteEpisodeStatus {
    let preferredFolderID: UUID?
    fileprivate let entireWork: Bool
    fileprivate let episodeKeys: Set<String>

    func label(for episode: Episode) -> String? {
        if entireWork { return "整部已收藏" }
        return episodeKeys.contains(VideoGroup.bookmarkKey(episode)) ? "已收藏" : nil
    }
}

@MainActor
final class FavoritesStore: ObservableObject {
    @Published private(set) var folders: [FavoriteFolder]

    private let defaults: UserDefaults
    private static let foldersKey = "favorite_folders"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.data(forKey: Self.foldersKey),
           let decoded = try? JSONDecoder().decode([FavoriteFolder].self, from: saved) {
            folders = decoded
        } else {
            folders = []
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

    func episodeStatus(for video: Video) -> FavoriteEpisodeStatus {
        var preferred: UUID?
        var keys = Set<String>()
        for folder in folders {
            for saved in folder.videos where VideoGroup.sameWork(saved, video) {
                // Whole-work favorites, including older entries, have no episode marks.
                guard let marks = folder.episodeMarks?[saved.id], !marks.isEmpty else {
                    return FavoriteEpisodeStatus(preferredFolderID: folder.id, entireWork: true, episodeKeys: [])
                }
                if preferred == nil { preferred = folder.id }
                keys.formUnion(marks)
            }
        }
        return FavoriteEpisodeStatus(preferredFolderID: preferred, entireWork: false, episodeKeys: keys)
    }

    @discardableResult
    func addUnmarkedEpisodes(_ episodes: [Episode], of video: Video, to folderID: UUID) -> Int {
        guard !episodes.isEmpty else { return 0 }
        let status = episodeStatus(for: video)
        guard !status.entireWork else { return 0 }
        var seen = status.episodeKeys
        let additions = episodes.filter { seen.insert(VideoGroup.bookmarkKey($0)).inserted }
        guard !additions.isEmpty, addEpisodes(additions, of: video, to: folderID) else { return 0 }
        return additions.count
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
        defaults.set(data, forKey: Self.foldersKey)
    }
}
