import Foundation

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

    // Download folders can recognise descriptive labels more liberally than
    // playback: a folder never authorises substituting one episode for another.
    private static let seasonPrefix = try! NSRegularExpression(
        pattern: #"^(?:s([0-9]{1,3})[._-]?(?=e[0-9])|第([0-9一二三四五六七八九十两]+)季)"#
    )
    private static let episodePrefix = try! NSRegularExpression(
        pattern: #"^(?:第|episode|ep|e)?[._-]?([0-9]{1,4}|[零〇一二三四五六七八九十百两]{1,6})(?:集|话|期|回|[:._-])"#
    )
    private static let episodeCount = try! NSRegularExpression(
        pattern: #"(?:全|共|更新至|第)[0-9一二三四五六七八九十百两]+(?:集|话|期)"#
    )

    static func downloadEpisodeNumber(_ episode: Episode) -> Int? {
        // Keep dates, split episodes, seasons and non-episode units intact.
        let label = compact(episode.name)
        guard !label.hasSuffix("话"), !label.hasSuffix("期") else { return nil }
        return episodeNumber(label)
    }

    static func downloadPosition(_ episode: Episode, of video: Video) -> (work: String?, order: Int?, series: Bool) {
        var label = compact(episode.name)
        if isMovie(label) { return (nil, nil, false) }

        // Some catalogues put every season in a single entry with S01E02
        // or 第一季第2集 labels. Keep these apart even with identical video IDs.
        var key = workKey(video)
        if let match = seasonPrefix.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
           let index = Range(match.range(at: 1), in: label) ?? Range(match.range(at: 2), in: label),
           let value = number(String(label[index])), let prefix = Range(match.range, in: label) {
            if !key.contains("第\(value)季") { key += "|season:\(value)" }
            label.removeSubrange(prefix)
        }
        let range = NSRange(label.startIndex..., in: label)
        if bonusLabel.firstMatch(in: label, range: range) != nil { return (key, nil, false) }
        if let order = episodeOrder(label) { return (key, order, true) }
        if let match = episodePrefix.firstMatch(in: label, range: range),
           let index = Range(match.range(at: 1), in: label),
           let n = number(String(label[index])) { return (key, n * 4, true) }
        let metadata = compact(video.remarks + " " + video.version)
        let series = episodeCount.firstMatch(in: metadata, range: NSRange(metadata.startIndex..., in: metadata)) != nil
        return (key, nil, series)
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
