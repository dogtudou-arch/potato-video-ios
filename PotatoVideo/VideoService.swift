import Foundation
import UIKit

struct Source: Hashable, Codable, Sendable {
    let name: String
    let url: String

    static let all: [Source] = [
        .init(name: "红牛资源", url: "https://www.hongniuzy2.com/api.php/provide/vod"),
        .init(name: "魔都资源", url: "https://www.mdzyapi.com/api.php/provide/vod"),
        .init(name: "量子资源", url: "https://cj.lziapi.com/api.php/provide/vod"),
        .init(name: "暴风资源", url: "https://bfzyapi.com/api.php/provide/vod"),
        .init(name: "非凡资源", url: "https://api.ffzyapi.com/api.php/provide/vod"),
        .init(name: "电影天堂", url: "https://caiji.dyttzyapi.com/api.php/provide/vod")
    ]
}

struct Video: Identifiable, Hashable, Codable, Sendable {
    let source: Source
    let vodID: String
    let title: String
    let year: String
    let remarks: String
    let version: String

    var id: String { source.url + "|" + vodID }

    var details: String {
        [year, remarks, quality].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var quality: String {
        if let measured = UserDefaults.standard.string(forKey: "quality_" + id), !measured.isEmpty {
            return "实测 " + measured
        }
        let text = version + " " + remarks + " " + title
        let pattern = "(?i)(2160p|4k|1080p|720p|480p|蓝光|超清|高清|标清)"
        if let range = text.range(of: pattern, options: .regularExpression) {
            return "标注 " + text[range].uppercased()
        }
        return ""
    }
}

struct FavoriteFolder: Identifiable, Codable {
    let id: UUID
    var name: String
    var videos: [Video]
}

struct Episode: Identifiable, Hashable, Codable {
    let name: String
    let url: URL
    var id: String { name + "|" + url.absoluteString }
}

enum UsageWindow {
    private static let startKey = "usage_start"
    private static let seenKey = "usage_last_seen"
    private static let deviceKey = "usage_device"
    private static let validity: TimeInterval = 36_500 * 24 * 60 * 60

    static func isActive() -> Bool {
        let defaults = UserDefaults.standard
        guard let device = UIDevice.current.identifierForVendor?.uuidString else { return false }
        let now = Date().timeIntervalSince1970
        if defaults.object(forKey: startKey) == nil && defaults.object(forKey: seenKey) == nil && defaults.object(forKey: deviceKey) == nil {
            defaults.set(now, forKey: startKey)
            defaults.set(now, forKey: seenKey)
            defaults.set(device, forKey: deviceKey)
        }
        let start = defaults.double(forKey: startKey)
        let seen = defaults.double(forKey: seenKey)
        guard start > 0, seen >= start, defaults.string(forKey: deviceKey) == device else { return false }
        let effectiveNow = max(now, seen)
        if effectiveNow - seen >= 60 || effectiveNow - start >= validity {
            defaults.set(effectiveNow, forKey: seenKey)
        }
        return effectiveNow - start < validity
    }
}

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


struct ChatEntry: Identifiable, Decodable {
    let id: Int
    let sender: String
    let text: String
    let sent_at: String

    var time: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: sent_at)?.formatted(date: .abbreviated, time: .shortened) ?? ""
    }
}

struct ChatPage: Decodable {
    let messages: [ChatEntry]
    let unread: Int
    let has_more: Bool
}

enum DeveloperAPI {
    static let unreadKey = "developer_chat_unread"
    static let key: String = {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: "developer_chat_key") { return value }
        let value = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(value, forKey: "developer_chat_key")
        return value
    }()

    @MainActor static func exchange(text: String? = nil, nonce: String? = nil, before: Int? = nil,
                                    read: Int? = nil, retry: Bool = true) async throws -> ChatPage {
        guard let id = UIDevice.current.identifierForVendor?.uuidString, let appID = Bundle.main.bundleIdentifier
        else { throw URLError(.userAuthenticationRequired) }
        var payload: [String: Any] = [
            "platform": UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "ios",
            "device_id": id, "app_id": appID, "chat_key": key
        ]
        if let text, let nonce { payload["text"] = text; payload["nonce"] = nonce }
        if let before { payload["before"] = before }
        if let read { payload["read_to"] = read; payload["ack_only"] = true }
        var request = URLRequest(url: URL(string: "https://rui.tail735079.ts.net/potato/api/chat")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 409 && retry {
            _ = await DeviceManagement.shared.canUse(force: true)
            return try await exchange(text: text, nonce: nonce, before: before, read: read, retry: false)
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(ChatPage.self, from: data)
    }
}

actor DeviceManagement {
    static let shared = DeviceManagement()
    private let endpoint = URL(string: "https://rui.tail735079.ts.net/potato/api/check")!
    private var inboxRevision = 0
    func refreshInbox() async -> Bool {
        let previous = inboxRevision
        _ = await canUse(force: true)
        return inboxRevision != previous
    }

    private var lastCheck: Date?
    private var inFlight: Task<Bool, Never>?
    private var allowed = !UserDefaults.standard.bool(forKey: "management_disabled")

    func canUse(force: Bool = false) async -> Bool {
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 300 { return allowed }
        if let inFlight {
            let result = await inFlight.value
            if force { return await refresh() }
            return result
        }
        let task = Task { await refresh() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func refresh(confirmDelivery: Bool = true) async -> Bool {
        guard let deviceID = UIDevice.current.identifierForVendor?.uuidString,
              let appID = Bundle.main.bundleIdentifier else { return allowed }
        let defaults = UserDefaults.standard
        let inbox = InboxEntry.items()
        let payload: [String: Any] = [
            "inbox": 1, "received_ids": inbox.map(\.id), "read_ids": inbox.filter(\.read).map(\.id),
            "platform": UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "ios",
            "device_id": deviceID, "app_id": appID,
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            "model": UIDevice.current.model, "os_version": UIDevice.current.systemVersion,
            "current_video": defaults.string(forKey: "management_current_video") ?? "",
            "presence": defaults.string(forKey: "management_presence") ?? "foreground",
            "chat_key": DeveloperAPI.key
        ]
        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 8)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let active = result["active"] as? Bool else { return allowed }
            allowed = active
            lastCheck = Date()
            UserDefaults.standard.set(!active, forKey: "management_disabled")
            if let unread = result["chat_unread"] as? Int {
                UserDefaults.standard.set(unread, forKey: DeveloperAPI.unreadKey)
            }
            if let messages = result["notices"] as? [[String: Any]],
               let encoded = try? JSONSerialization.data(withJSONObject: messages) {
                await InboxEntry.receive(encoded)
                inboxRevision += 1
                if confirmDelivery && result["ack_required"] as? Bool == true {
                    return await refresh(confirmDelivery: false)
                }
            }
        } catch { /* Keep the last confirmed status until the server is reachable. */ }
        return allowed
    }
}

enum VideoAPI {
    enum Failure: Error { case unavailable, invalidResponse }

    private static func fetch(_ source: Source, query: [URLQueryItem]) async throws -> [[String: Any]] {
        guard UsageWindow.isActive() else { throw Failure.unavailable }
        guard await DeviceManagement.shared.canUse() else { throw Failure.unavailable }
        guard var components = URLComponents(string: source.url) else { throw Failure.invalidResponse }
        components.queryItems = query
        guard let url = components.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard UsageWindow.isActive(), (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["list"] as? [[String: Any]] else { throw Failure.invalidResponse }
        return list
    }

    static func search(_ title: String, source: Source) async throws -> [Video] {
        let list = try await fetch(source, query: [
            .init(name: "ac", value: "videolist"),
            .init(name: "wd", value: title),
            .init(name: "pg", value: "1")
        ])
        return list.compactMap { item in
            let name = string(item["vod_name"])
            guard !name.isEmpty else { return nil }
            return Video(source: source, vodID: string(item["vod_id"]), title: name,
                         year: string(item["vod_year"]), remarks: string(item["vod_remarks"]),
                         version: string(item["vod_version"]))
        }
    }

    static func episodes(for video: Video) async throws -> [Episode] {
        let list = try await fetch(video.source, query: [
            .init(name: "ac", value: "videolist"),
            .init(name: "ids", value: video.vodID)
        ])
        guard let item = list.first else { throw Failure.invalidResponse }
        let playURL = string(item["vod_play_url"])
        var fallback: [Episode] = []
        for group in playURL.components(separatedBy: "$$$") {
            let episodes: [Episode] = group.components(separatedBy: "#").compactMap { entry in
                guard let split = entry.firstIndex(of: "$"),
                      let url = URL(string: String(entry[entry.index(after: split)...])),
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
                return Episode(name: String(entry[..<split]), url: url)
            }
            if episodes.isEmpty { continue }
            if fallback.isEmpty { fallback = episodes }
            if episodes.contains(where: { $0.url.absoluteString.contains(".m3u8") }) { return episodes }
        }
        return fallback
    }

    private static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
}
