import Combine
import Foundation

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
