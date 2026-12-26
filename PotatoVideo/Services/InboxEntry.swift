import Foundation

struct InboxEntry: Codable, Identifiable {
    let id: String
    let title: String
    let body: String
    let version: String?
    let download: String?
    var read: Bool

    static let key = "potato_inbox_v1"
    static func items(_ data: Data? = UserDefaults.standard.data(forKey: key)) -> [InboxEntry] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([InboxEntry].self, from: data)) ?? []
    }

    @MainActor static func save(_ entries: [InboxEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @MainActor static func receive(_ data: Data) {
        guard var incoming = try? JSONDecoder().decode([InboxEntry].self, from: data) else { return }
        let seen = Set(items().filter(\.read).map(\.id))
        for index in incoming.indices where seen.contains(incoming[index].id) {
            incoming[index].read = true
        }
        save(incoming)
    }

    @MainActor static func markRead(_ id: String) {
        var list = items()
        guard let index = list.firstIndex(where: { $0.id == id }), !list[index].read else { return }
        list[index].read = true
        save(list)
        Task { _ = await DeviceManagement.shared.canUse(force: true) }
    }

    var downloadURL: URL? {
        guard let download, download.hasPrefix("/potato/api/releases/") else { return nil }
        return URL(string: "https://rui.tail735079.ts.net" + download)
    }
}
