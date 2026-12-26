import Foundation

@main
struct VideoGroupTests {
    static func main() {
        func video(_ source: Int, _ name: String = "山海之间", _ year: String = "2025",
                   version: String = "", remarks: String = "", id: String = "1") -> Video {
            Video(source: Source.all[source], vodID: id, title: name,
                  year: year, remarks: remarks, version: version)
        }

        let first = video(0, version: "1080P", remarks: "更新至16集")
        let second = video(1, "山海 之间（2025）", "2025年", version: "720P", remarks: "更新至13集")
        let otherYear = video(2, "山海之间", "2021")
        let otherSeason = video(3, "山海之间 第二季")
        let sameSeason = video(4, "山海之间第2季")
        let dubbed = video(5, version: "粤语")
        let recut = video(2, version: "导演剪辑版", id: "2")
        let inputs = [second, otherSeason, otherYear, first, sameSeason, dubbed, recut, first]
        let groups = VideoGroup.group(inputs)
        precondition(groups.count == 5 && VideoGroup.group([]).isEmpty)
        precondition(groups.map(\.id) == VideoGroup.group(Array(inputs.reversed())).map(\.id))
        precondition(VideoGroup.sameWork(first, second) && VideoGroup.sameWork(otherSeason, sameSeason))
        precondition(!VideoGroup.sameWork(first, otherYear) && !VideoGroup.sameWork(first, otherSeason))
        precondition(!VideoGroup.sameWork(first, dubbed) && !VideoGroup.sameWork(first, recut))
        precondition(!VideoGroup.sameWork(first, video(1, "山海之间", "")))
        precondition(first.shortSourceName == "红牛" && dubbed.shortSourceName == "电影天堂")
        let original = VideoGroup.containing(first, in: [second, otherYear, video(0, id: "new")])
        precondition(original.videos == [first, second])
        precondition(VideoGroup.containing(first, in: []).videos == [first])

        let title = UUID().uuidString
        let a = video(0, title), b = video(1, title)
        let both = VideoGroup.group([b, a])[0]
        defer {
            UserDefaults.standard.removeObject(forKey: "preferred-source-v1." + both.id)
            UserDefaults.standard.removeObject(forKey: "source-choice-v1." + both.id)
        }
        precondition(both.preferred == a && both.remembered == nil)
        both.remember(b)
        precondition(VideoGroup.savedChoice(for: a) == b)
        precondition(VideoGroup.group([a])[0].preferred == a)
        precondition(VideoGroup.group([a, b])[0].remembered == b)
        precondition(VideoGroup.group([video(1, title, "2023")])[0].remembered == nil)
        both.remember(otherSeason)
        precondition(both.preferred == b)

        func match(_ label: String, _ options: [String]) -> String? {
            func episode(_ name: String) -> Episode {
                Episode(name: name, url: URL(string: "https://example.invalid/play")!)
            }
            return VideoGroup.matchingEpisode(episode(label), in: options.map(episode))?.name
        }
        precondition(match("第一集", ["第2集", "01"]) == "01")
        precondition(match("第十二集", ["第1集", "EP012"]) == "EP012")
        precondition(match("ＥＰ０３", ["第 三 话"]) == "第 三 话")
        precondition(match("101", ["第一百零一集"]) == "第一百零一集")
        precondition(match("正片", ["HD中字"]) == "HD中字")
        precondition(match("1080P", ["正片"]) == "正片")
        precondition(match("20240102", ["20240101", "20240102"]) == "20240102")
        precondition(match("第2集", ["第1集", "第3集"]) == nil)
        precondition(match("第2集", ["02", "EP2"]) == nil)
        precondition(match("第2集", ["第2集", "第2集"]) == nil)
        precondition(match("第2集上", ["第2集下", "第2集"]) == nil)
        precondition(match("S02E03", ["S01E03", "03"]) == nil)
        precondition(match("正片", ["预告片"]) == nil)
        precondition(match("第1集", ["正片"]) == nil)
        precondition(match("", [""]) == nil && match("1", []) == nil)
        print("Video grouping, source preferences and episode matching passed")
    }
}
