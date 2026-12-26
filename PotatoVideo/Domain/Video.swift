import Foundation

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

extension Video {
    var shortSourceName: String {
        let name = source.name
        return name.count > 2 && name.hasSuffix("资源") ? String(name.dropLast(2)) : name
    }
}

struct Episode: Identifiable, Hashable, Codable {
    let name: String
    let url: URL
    var id: String { name + "|" + url.absoluteString }
}
