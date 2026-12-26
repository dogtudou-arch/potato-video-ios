import Foundation
import SwiftUI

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
        testNeighbors()
        try! testEpisodeFavorites(original: first, alternate: second, unrelated: otherSeason)
        let safe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        for window in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393),
                       CGSize(width: 1024, height: 1366), CGSize(width: 740, height: 510)] {
            for wide in [true, false] {
                let canvas = PlaybackCanvas(window: window, safe: safe, landscape: wide)
                let full = PlaybackCanvas(window: window, safe: EdgeInsets(), landscape: wide)
                precondition(canvas.center == CGPoint(x: window.width/2, y: window.height/2))
                precondition(full.center == canvas.center && full.size == canvas.size)
                precondition((canvas.size.width > canvas.size.height) == wide)
                if canvas.angle == 0 { precondition(canvas.size == window) }
                else {
                    precondition(canvas.size.width == window.height && canvas.size.height == window.width)
                    if wide { precondition(canvas.controls.leading == 59 && canvas.controls.trailing == 34) }
                }
            }
        }
        let episodes = ["第1集", "第2集", "第3集"].map { Episode(name: $0, url: URL(fileURLWithPath: "/mock")) }
        let queue = EpisodeQueue(episodes[1], in: Array(episodes.reversed()), localOnly: true)
        precondition(queue.previous == episodes[0] && queue.next == episodes[2] && queue.localOnly)
        precondition(queue.autoplayNext == episodes[2])
        precondition(EpisodeQueue(episodes[2], in: episodes).autoplayNext == nil)
        precondition(EpisodeQueue(episodes[0], in: [episodes[0]]).autoplayNext == nil)
        let sparse = EpisodeQueue(episodes[0], in: [episodes[0], episodes[2]], localOnly: true)
        precondition(sparse.autoplayNext == nil && sparse.next == episodes[2])
        let trailer = Episode(name: "第2集预告", url: URL(fileURLWithPath: "/trailer"))
        let changed = Episode(name: "EP02", url: URL(fileURLWithPath: "/alternate"))
        let ordered = EpisodeQueue(episodes[0], in: [changed, trailer, episodes[0]])
        precondition(ordered.autoplayNext == changed)
        print("Autoplay queue passed: reversed, trailer, missing download, last and single")
        let old = Watched(video: first, episode: episodes[0], seconds: 38.5, duration: 90)
        let legacy = try! JSONDecoder().decode(Watched.self, from: JSONEncoder().encode(old))
        precondition(legacy.position(for: episodes[0]) == 38.5 && legacy.position(for: episodes[1]) == 0)
        var secondRow = Watched(video: first, episode: episodes[1], seconds: 8.25, duration: 90)
        secondRow.carryPositions(from: legacy)
        let alternate = Episode(name: "EP01", url: URL(fileURLWithPath: "/different"))
        precondition(secondRow.position(for: alternate) == 38.5)
        var finished = Watched(video: second, episode: alternate, seconds: 90, duration: 90)
        finished.carryPositions(from: secondRow)
        precondition(finished.position(for: episodes[0]) == 0 && finished.position(for: episodes[1]) == 8.25)
        precondition(finished.position(for: episodes[2]) == 0)
        print("Window centering, rotation, per-episode bookmarks and completion passed")
        print("Video grouping, source preferences, episode matching and navigation passed")
    }

    private static func testEpisodeFavorites(original: Video, alternate: Video, unrelated: Video) throws {
        struct OldFolder: Codable {
            let id: UUID
            let name: String
            let videos: [Video]
        }
        let legacy = OldFolder(id: UUID(), name: "追剧", videos: [original])
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let oldData = try encoder.encode([legacy])
        var folder = try decoder.decode([FavoriteFolder].self, from: oldData)[0]
        let one = Episode(name: "第1集", url: URL(fileURLWithPath: "/1"))
        let alias = Episode(name: "EP01", url: URL(fileURLWithPath: "/other/01"))
        let two = Episode(name: "第2集", url: URL(fileURLWithPath: "/2"))
        precondition(folder.id == legacy.id && folder.name == legacy.name && folder.videos == [original])
        precondition(folder.markedEpisodeKeys(for: original).isEmpty)
        precondition(!folder.addEpisodes([], of: unrelated) && folder.videos == [original])
        precondition(folder.addEpisodes([alias, alias], of: alternate))
        precondition(!folder.addEpisodes([one], of: original))
        precondition(folder.addEpisodes([one, two], of: original))
        precondition(folder.videos == [original] && folder.markedEpisodeKeys(for: unrelated).isEmpty)
        let expected = Set([one, two].map(VideoGroup.bookmarkKey))
        precondition(folder.markedEpisodeKeys(for: alternate) == expected)
        precondition(folder.addEpisodes([one], of: unrelated))
        precondition(folder.videos == [original, unrelated])

        let newData = try encoder.encode([folder])
        let stillReadable = try decoder.decode([OldFolder].self, from: newData)[0]
        precondition(stillReadable.videos == folder.videos)
        var restored = try decoder.decode([FavoriteFolder].self, from: newData)[0]
        precondition(restored.markedEpisodeKeys(for: original) == expected)
        precondition(restored.markedEpisodeKeys(for: alternate) == expected)
        restored.removeVideo(original)
        precondition(restored.videos == [unrelated])
        precondition(restored.markedEpisodeKeys(for: unrelated) == [VideoGroup.bookmarkKey(one)])
        restored.videos.append(original)
        precondition(restored.markedEpisodeKeys(for: alternate).isEmpty)
        print("Local episode favourites: legacy folders, alternate sources, deduplication, persistence and removal passed")
    }

    private static func testNeighbors() {
        func playlist(_ labels: [String], source: String = "primary") -> [Episode] {
            labels.enumerated().map { index, name in
                Episode(name: name, url: URL(string: "https://example.invalid/\(source)/\(index)")!)
            }
        }
        func check(_ list: [Episode], _ current: Int, previous: Int?, next: Int?) {
            let item = list[current]
            precondition(VideoGroup.neighbor(of: item, in: list, direction: -1) == previous.map { list[$0] })
            precondition(VideoGroup.neighbor(of: item, in: list, direction: 1) == next.map { list[$0] })
        }
        let normal = playlist(["第1集", "第2集", "第3集"])
        check(normal, 0, previous: nil, next: 1)
        check(normal, 1, previous: 0, next: 2)
        check(normal, 2, previous: 1, next: nil)
        let reverse = playlist(["第4集预告", "EP03", "花絮1", "02", "第2集", "第一集", "预告片"], source: "backup")
        check(reverse, 3, previous: 5, next: 1)
        check(reverse, 4, previous: 5, next: 1)
        check(reverse, 1, previous: 3, next: nil)
        check(reverse, 5, previous: nil, next: 3)
        precondition(VideoGroup.neighbor(of: normal[1], in: reverse, direction: 1) == reverse[1])
        let target = playlist(["05", "04", "02", "01"], source: "other")
        precondition(VideoGroup.neighbor(of: normal[1], in: target, direction: 1) == target[1])
        precondition(VideoGroup.neighbor(of: normal[2], in: target, direction: 1) == nil)
        let keys = playlist(["第02集", "EP2", "第二集", "02", "第2集上", "第二集（上）", "第2集下",
                             "第2集预告", "第2集花絮", "正片", "HD中字", "开 篇", "开篇", "", ""])
            .map(VideoGroup.bookmarkKey)
        precondition(Set(keys.prefix(4)).count == 1 && keys[4] == keys[5])
        precondition(Set([keys[0], keys[4], keys[6], keys[7], keys[8], keys[9]]).count == 6)
        precondition(keys[9] == keys[10] && keys[11] == keys[12] && keys[13] != keys[14])
        precondition(VideoGroup.bookmarkKey(normal[1]) == VideoGroup.bookmarkKey(target[2]))
        check(playlist(["开篇", "片花", "远行", "远行", "归途", "花絮"]), 2, previous: 0, next: 4)
        check(playlist(["", "", ""]), 1, previous: 0, next: 2)
        check(playlist(["下集", "中集", "上集"]), 1, previous: 2, next: 0)
        check(playlist(["第2集（下）", "第2集上", "第1集下", "第1集上"]), 1, previous: 2, next: 0)
        check(playlist(["20251225", "20251224", "20251223"]), 1, previous: 2, next: 0)
        check(playlist(["预告", "HD", "正片", "幕后花絮"]), 1, previous: nil, next: nil)
        check(playlist(["正片"]), 0, previous: nil, next: nil)
        precondition(VideoGroup.neighbor(of: normal[0], in: [], direction: 1) == nil)
        precondition(VideoGroup.neighbor(of: normal[0], in: normal, direction: 0) == nil)
    }
}
