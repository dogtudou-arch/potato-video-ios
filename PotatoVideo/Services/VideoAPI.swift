import Foundation

enum VideoAPI {
    enum Failure: Error { case unavailable, invalidResponse }

    private static func fetch(_ source: Source, query: [URLQueryItem]) async throws -> [[String: Any]] {
        guard await UsageWindow.isActive() else { throw Failure.unavailable }
        guard await DeviceManagement.shared.canUse() else { throw Failure.unavailable }
        guard var components = URLComponents(string: source.url) else { throw Failure.invalidResponse }
        components.queryItems = query
        guard let url = components.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard await UsageWindow.isActive(), (response as? HTTPURLResponse)?.statusCode == 200,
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
