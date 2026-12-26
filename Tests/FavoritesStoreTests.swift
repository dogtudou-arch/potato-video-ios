import Foundation

@main
struct FavoritesStoreTests {
    // This is the original on-disk schema, without episodeMarks.
    private struct LegacyFolder: Codable {
        let id: UUID
        let name: String
        let videos: [Video]
    }

    @MainActor
    static func main() throws {
        let suite = "PotatoVideo.FavoritesStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = "favorite_folders"
        let original = Video(source: Source.all[0], vodID: "101", title: "山海之间",
                             year: "2025", remarks: "", version: "")
        let alternate = Video(source: Source.all[1], vodID: "202", title: "山海 之间（2025）",
                              year: "2025年", remarks: "", version: "")
        let one = Episode(name: "第1集", url: URL(fileURLWithPath: "/1"))
        let alias = Episode(name: "EP01", url: URL(fileURLWithPath: "/other/1"))
        let two = Episode(name: "第2集", url: URL(fileURLWithPath: "/2"))

        let legacy = LegacyFolder(id: UUID(), name: "追剧", videos: [original])
        let oldData = try JSONEncoder().encode([legacy])
        defaults.set(oldData, forKey: key)
        defaults.set("untouched", forKey: "other_setting")
        let store = FavoritesStore(defaults: defaults)
        precondition(store.folders.map(\.id) == [legacy.id])
        precondition(store.folders[0].name == legacy.name && store.folders[0].videos == [original])
        precondition(store.contains(alternate, in: legacy.id))
        precondition(store.folders[0].markedEpisodeKeys(for: alternate).isEmpty)
        store.add(alternate, to: legacy.id)
        precondition(!store.addEpisodes([], of: original, to: legacy.id))
        precondition(!store.addEpisodes([one], of: original, to: UUID()))
        precondition(store.createFolder(" \n ") == nil)
        precondition(defaults.data(forKey: key) == oldData)

        precondition(store.addEpisodes([alias, alias], of: alternate, to: legacy.id))
        precondition(!store.addEpisodes([one], of: original, to: legacy.id))
        let extra = store.createFolder("  精选\n")!
        precondition(store.addEpisodes([two], of: alternate, to: extra))
        let restored = FavoritesStore(defaults: UserDefaults(suiteName: suite)!)
        precondition(restored.folders.map(\.name) == [legacy.name, "精选"])
        precondition(restored.folders[0].videos == [original] && restored.folders[1].videos == [alternate])
        precondition(restored.folders[0].markedEpisodeKeys(for: original) == [VideoGroup.bookmarkKey(one)])
        precondition(restored.folders[1].markedEpisodeKeys(for: original) == [VideoGroup.bookmarkKey(two)])

        precondition(restored.addEpisodes([one, two], of: original, to: legacy.id))
        let appended = FavoritesStore(defaults: defaults)
        let both = Set([one, two].map(VideoGroup.bookmarkKey))
        precondition(appended.folders[0].markedEpisodeKeys(for: alternate) == both)
        let oldReader = try JSONDecoder().decode([LegacyFolder].self, from: defaults.data(forKey: key)!)
        precondition(oldReader.map(\.videos) == [[original], [alternate]])

        appended.remove(original, from: legacy.id)
        let removed = FavoritesStore(defaults: defaults)
        precondition(removed.folders[0].videos.isEmpty && removed.folders[0].episodeMarks == nil)
        precondition(removed.contains(original, in: extra))
        removed.add(original, to: legacy.id)
        removed.deleteFolder(extra)
        let readded = FavoritesStore(defaults: defaults)
        precondition(readded.folders.map(\.id) == [legacy.id] && readded.contains(original, in: legacy.id))
        precondition(readded.folders[0].markedEpisodeKeys(for: original).isEmpty)
        readded.clearFolders()
        precondition(FavoritesStore(defaults: defaults).folders.isEmpty)
        precondition(defaults.string(forKey: "other_setting") == "untouched")
        print("Favorites store passed: legacy data, cross-source marks, persistence and cleanup")
    }
}
