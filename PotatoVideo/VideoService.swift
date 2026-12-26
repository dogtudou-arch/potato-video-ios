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

    // Older folders only have id, name and videos. Marks belong to the
    // existing saved entry, even when playback switches to another source.
    var episodeMarks: [String: Set<String>]?

    func markedEpisodeKeys(for video: Video) -> Set<String> {
        guard let marks = episodeMarks,
              let saved = videos.first(where: { VideoGroup.sameWork($0, video) }) else { return [] }
        return marks[saved.id] ?? []
    }

    @discardableResult
    mutating func addEpisodes(_ episodes: [Episode], of video: Video) -> Bool {
        guard !episodes.isEmpty else { return false }
        let saved = videos.first { VideoGroup.sameWork($0, video) }
        let key = (saved ?? video).id
        var marks = episodeMarks ?? [:]
        let count = marks[key]?.count ?? 0
        marks[key, default: []].formUnion(episodes.map(VideoGroup.bookmarkKey))
        guard marks[key]?.count != count else { return false }
        if saved == nil { videos.append(video) }
        episodeMarks = marks
        return true
    }

    mutating func removeVideo(_ video: Video) {
        videos.removeAll { $0.id == video.id }
        episodeMarks?.removeValue(forKey: video.id)
        if episodeMarks?.isEmpty == true { episodeMarks = nil }
    }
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

// MARK: - Video source groups

extension Video {
    var shortSourceName: String {
        let name = source.name
        return name.count > 2 && name.hasSuffix("资源") ? String(name.dropLast(2)) : name
    }
}

struct VideoGroup: Identifiable, Sendable {
    let id: String
    let videos: [Video]

    private static let sourceOrder = Source.all.map(\.url)
    private var preferenceKey: String { "preferred-source-v1." + id }

    var remembered: Video? {
        guard let source = UserDefaults.standard.string(forKey: preferenceKey) else { return nil }
        return videos.first { $0.source.url == source }
    }

    var preferred: Video { remembered ?? videos[0] }

    // A saved favourite may predate the last switch. Keep its original link
    // intact and resolve the newer preference without sending another search.
    static func savedChoice(for video: Video) -> Video? {
        guard let data = UserDefaults.standard.data(forKey: "source-choice-v1." + workKey(video)),
              let saved = try? JSONDecoder().decode(Video.self, from: data),
              Source.all.contains(saved.source), sameWork(video, saved) else { return nil }
        return saved
    }

    func remember(_ video: Video) {
        guard videos.contains(where: { $0.id == video.id }) else { return }
        UserDefaults.standard.set(video.source.url, forKey: preferenceKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(video), forKey: "source-choice-v1." + id)
    }

    private init(id: String, entries: [Video]) {
        self.id = id
        var seen = Set<String>()
        videos = entries.filter { seen.insert($0.source.url).inserted }.sorted { lhs, rhs in
            let left = Self.sourceOrder.firstIndex(of: lhs.source.url) ?? Int.max
            let right = Self.sourceOrder.firstIndex(of: rhs.source.url) ?? Int.max
            return (left, lhs.id) < (right, rhs.id)
        }
    }

    static func group(_ videos: [Video]) -> [VideoGroup] {
        let groups = Dictionary(grouping: videos, by: workKey)
        return groups.keys.sorted().map { VideoGroup(id: $0, entries: groups[$0]!) }
    }

    // Keep a saved item's original link even if its source no longer returns it in a search.
    static func containing(_ video: Video, in results: [Video]) -> VideoGroup {
        let id = workKey(video)
        return VideoGroup(id: id, entries: [video] + results.filter { workKey($0) == id })
    }

    static func sameWork(_ lhs: Video, _ rhs: Video) -> Bool {
        (!lhs.vodID.isEmpty && lhs.id == rhs.id) || workKey(lhs) == workKey(rhs)
    }

    private static func compact(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
    }

    // Year and edition form part of the key. Do not let a missing year bridge two remakes.
    private static let editions = try! NSRegularExpression(
        pattern: "粤语|国语|普通话|英语|日语|韩语|原声|配音版|导演剪辑版|加长版|未删减版|精编版|重制版|修复版|剧场版|电影版|剧版|动画版|真人版|海外版|预告片|解说"
    )
    private static let season = try! NSRegularExpression(pattern: "第([0-9一二三四五六七八九十两]+)季")

    private static func workKey(_ video: Video) -> String {
        var title = compact(video.title)
        let year = compact(video.year).trimmingCharacters(in: CharacterSet(charactersIn: "年"))
        if !year.isEmpty && title.hasSuffix("(" + year + ")") {
            title.removeLast(year.count + 2)
        }
        if let match = season.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
           let range = Range(match.range(at: 1), in: title), let n = number(String(title[range])) {
            title.replaceSubrange(range, with: String(n))
        }
        let annotations = compact(video.version + " / " + video.remarks)
        let tags = editions.matches(in: annotations, range: NSRange(annotations.startIndex..., in: annotations))
            .compactMap { Range($0.range, in: annotations).map { String(annotations[$0]) } }
        return [title.isEmpty ? video.id : title, year, Set(tags).sorted().joined(separator: ",")].joined(separator: "|")
    }

    // Exact names also identify dated shows and specials. Never substitute an episode by list position.
    static func matchingEpisode(_ episode: Episode, in list: [Episode]) -> Episode? {
        let label = compact(episode.name)
        guard !label.isEmpty else { return nil }
        let exact = list.filter { compact($0.name) == label }
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        if let index = episodeNumber(label) {
            let matches = list.filter { episodeNumber(compact($0.name)) == index }
            return matches.count == 1 ? matches.first : nil
        }
        if list.count == 1, let only = list.first, isMovie(label), isMovie(compact(only.name)) { return only }
        return nil
    }

    // Scoped by the work in the local library. Only unambiguous episode labels
    // share progress across sources. Trailers and other named extras stay distinct.
    static func bookmarkKey(_ episode: Episode) -> String {
        let label = compact(episode.name)
        guard !label.isEmpty else { return episode.id }
        if let n = episodeNumber(label) { return "episode:\(n)" }
        if isMovie(label) { return "movie" }
        if let part = partOrder(label) { return "part:\(part)" }
        return "name:" + label
    }

    // Recompute from the active source. Labels can be in descending order, or
    // duplicated when a provider includes more than one link for the same episode.
    static func neighbor(of episode: Episode, in episodes: [Episode], direction: Int) -> Episode? {
        guard direction == -1 || direction == 1, episodes.count > 1 else { return nil }
        let items = episodes.compactMap { item -> (episode: Episode, label: String, order: Int?)? in
            let label = compact(item.name)
            let range = NSRange(label.startIndex..., in: label)
            guard bonusLabel.firstMatch(in: label, range: range) == nil else { return nil }
            return (item, label, episodeOrder(label))
        }
        let playable = items.map { $0.episode }
        guard let index = playable.firstIndex(of: episode) ??
                matchingEpisode(episode, in: playable).flatMap({ playable.firstIndex(of: $0) }) else { return nil }
        let current = items[index]
        if let order = current.order, items.allSatisfy({ $0.order != nil }) {
            var best: Episode?
            var distance = Int.max
            for item in items {
                guard let candidate = item.order else { continue }
                let delta = (candidate - order) * direction
                if delta > 0 && delta < distance {
                    best = item.episode
                    distance = delta
                }
            }
            return best
        }

        // Named and unlabelled episodes keep provider order. If other entries
        // reveal a descending list, walk that list in the opposite direction.
        let numbers = items.compactMap { $0.order }
        let step = (numbers.first ?? 0) > (numbers.last ?? 0) ? -direction : direction
        let movie = isMovie(current.label)
        var next = index + step
        while items.indices.contains(next) {
            let item = items[next]
            next += step
            if item.episode == current.episode || (!current.label.isEmpty && item.label == current.label) { continue }
            if let order = current.order, item.order == order { continue }
            if movie && isMovie(item.label) { continue }
            return item.episode
        }
        return nil
    }

    // A manual skip can choose the next available item. Automatic playback
    // must not skip a missing numbered episode, especially in Downloads.
    static func consecutive(_ current: Episode, _ next: Episode) -> Bool {
        if let n = episodeNumber(compact(current.name)), let m = episodeNumber(compact(next.name)) {
            return m == n + 1
        }
        return current != next
    }

    private static let bonusLabel = try! NSRegularExpression(
        pattern: "预告|預告|花絮|片花|宣传片|先导片|幕后|彩蛋|抢先看|精彩片段|trailer|teaser|preview"
    )
    private static let partLabel = try! NSRegularExpression(
        pattern: #"^(.*?)[(【\[]?([上中下])(?:集|篇|部|期|半集|半场)?[)】\]]?$"#
    )

    private static func episodeOrder(_ label: String) -> Int? {
        if let n = episodeNumber(label) { return n * 4 }
        if label.count == 8, let date = Int(label) { return date * 4 }
        return partOrder(label)
    }

    private static func partOrder(_ label: String) -> Int? {
        guard let match = partLabel.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let prefix = Range(match.range(at: 1), in: label),
              let part = Range(match.range(at: 2), in: label) else { return nil }
        let name = String(label[prefix])
        guard let n = name.isEmpty ? 0 : episodeNumber(name) else { return nil }
        return n * 4 + (label[part] == "上" ? 1 : label[part] == "中" ? 2 : 3)
    }

    private static func isMovie(_ label: String) -> Bool {
        label.range(of: "^(正片|电影|高清版?|超清|蓝光|hd|bd|480p|720p|1080p|2160p|4k)(国语|粤语|中字|国语中字|高清)?$",
                    options: .regularExpression) != nil
    }

    private static let episodeLabel = try! NSRegularExpression(
        pattern: "^(?:第|episode|ep|e)?([0-9]{1,4}|[零〇一二三四五六七八九十百两]{1,6})(?:集|话|期)?$"
    )

    private static func episodeNumber(_ label: String) -> Int? {
        guard let match = episodeLabel.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let range = Range(match.range(at: 1), in: label) else { return nil }
        return number(String(label[range]))
    }

    private static func number(_ text: String) -> Int? {
        if let n = Int(text) { return n }
        let digits = Array("零一二三四五六七八九")
        var total = 0, previousUnit = 1000
        var digit: Int?
        for character in text {
            if character == "十" || character == "百" {
                let unit = character == "十" ? 10 : 100
                guard unit < previousUnit else { return nil }
                total += (digit ?? 1) * unit
                previousUnit = unit
                digit = nil
            } else {
                let symbol: Character = character == "两" ? "二" : (character == "〇" ? "零" : character)
                guard digit == nil || digit == 0, let value = digits.firstIndex(of: symbol) else { return nil }
                digit = value
            }
        }
        return total + (digit ?? 0)
    }
}
