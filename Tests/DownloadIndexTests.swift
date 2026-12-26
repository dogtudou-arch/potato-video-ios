import Foundation

@main
struct DownloadIndexTests {
    private struct OriginalRow: Encodable {
        let id: String
        let video: Video
        let episode: Episode
        let path: String
        let progress: Double
    }

    static func main() throws {
        let fm = FileManager.default
        let suite = "potato.download.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let media = LocalMedia(home: root)
        let index = DownloadIndex(defaults: defaults, media: media)
        let video = Video(source: Source.all[0], vodID: "test", title: "示例",
                          year: "2026", remarks: "", version: "")
        let episode = Episode(name: "第1集", url: URL(string: "https://example.invalid/episode.m3u8")!)
        let playlist = episode.url.absoluteString
        let folder = "Library/com.apple.UserManagedAssets.fixture/"
        func package(_ name: String, complete: String) throws -> String {
            let path = folder + name + ".movpkg"
            let directory = root.appendingPathComponent(path, isDirectory: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let xml = """
            <Package>
                <MasterPlaylist><NetworkURL>\(playlist)</NetworkURL></MasterPlaylist>
                <Stream><Complete>YES</Complete></Stream>
                <Stream><Complete>\(complete)</Complete></Stream>
            </Package>
            """
            try Data(xml.utf8).write(to: directory.appendingPathComponent("boot.xml"))
            return path
        }
        let complete = try package("ready", complete: "YES")
        let fragmentDir = try package("partial", complete: "NO")
        let oldDir = try package("old", complete: "NO")
        func add(_ name: String, in path: String, bytes: Int) throws {
            let stream = root.appendingPathComponent(path + "/test")
            try fm.createDirectory(at: stream, withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: stream.appendingPathComponent(name))
        }
        try add("a.frag", in: fragmentDir, bytes: 4)
        try add("b.frag", in: fragmentDir, bytes: 7)
        try add("boot.xml", in: fragmentDir, bytes: 36)
        try add("previous.frag", in: oldDir, bytes: 28)
        try fm.createSymbolicLink(at: root.appendingPathComponent(fragmentDir + "/test/link.frag"),
                                 withDestinationURL: root.appendingPathComponent(oldDir + "/test/previous.frag"))
        func bytes(_ path: String, since start: Date = .distantPast) -> Int64? {
            media.transferSamples(for: [playlist], since: [playlist: start], knownPaths: [playlist: path])[playlist]?.bytes
        }
        precondition(bytes(fragmentDir) == 11 && bytes(oldDir) == 28 && bytes(complete) == nil)
        precondition(bytes(fragmentDir, since: Date().addingTimeInterval(60)) == nil)
        let newest = media.transferSamples(for: [playlist], since: [:], knownPaths: [:])[playlist]?.bytes
        let fixture = root.appendingPathComponent(folder)
        let canonical = media.relative(fixture) ?? "missing"
        precondition(newest == 28 || newest == 11 || newest == nil)
        precondition(canonical == String(folder.dropLast()), "Incorrectly resolved package folder: \(canonical)")
        precondition(media.transferSamples(for: ["unrelated"], since: [:], knownPaths: [:]).isEmpty)
        print("HLS samples passed: correct package, partial fragments, old attempts, symlinks")
        precondition(media.completedPackages()[playlist] == [complete])
        precondition(media.file("Library/../" + complete) == nil)
        precondition(media.relative(root.appendingPathComponent("tmp/sample.mp4")) == nil)

        let legacy = OriginalRow(id: "a", video: video, episode: episode, path: complete, progress: 1)
        defaults.set(try JSONEncoder().encode([legacy]), forKey: "local-downloads-v1")
        var rows = index.load()
        precondition(rows.count == 1 && rows[0].path == complete && rows[0].status == "已下载")
        precondition(rows[0].receivedData == nil && rows[0].lastActivity == nil)
        let legacyGroups = DownloadGroup.completed(rows)
        precondition(legacyGroups.count == 1 && legacyGroups[0].isSeries)
        precondition(legacyGroups[0].rows.map(\.id) == [legacy.id])
        rows[0].verifyOnly = true
        rows[0].copies = [complete]
        var other = SavedEpisode(video: video, episode: episode)
        other.pendingPath = complete
        rows.append(other)
        index.save(rows)
        let restored = DownloadIndex(defaults: defaults, media: media).load()
        precondition(restored.count == 2 && restored[0].verifyOnly == true)
        precondition(restored[0].copies == [complete] && restored[1].pendingPath == complete)
        try index.deleteFiles([complete], owner: legacy.id, rows: restored)
        precondition(media.file(complete) != nil)
        try index.deleteFiles([complete], owner: legacy.id, rows: [restored[0]])
        let missing = index.load()[0]
        precondition(missing.path == nil && missing.error == "文件已失效")
        precondition(DownloadGroup.completed([missing]).isEmpty)
        print("Download index passed: local paths, completed HLS, legacy data, shared files and missing files")

        let ready = try package("episode-1", complete: "YES")
        checkProgress(index, video: video)
        checkQueue(index, video: video)
        checkStates(index, video: video, episode: episode, path: ready)
        try checkCompletedGroups(index, video: video) { try package($0, complete: "YES") }
        try checkTransferGroups(index, video: video) { try package($0, complete: "YES") }

        // Noncontiguous selection: one HLS download, one partial transfer
        // and an owned MP4. Retained rows can reference files in any field.
        let shared = try package("shared", complete: "YES")
        let retainedPending = try package("retained-pending", complete: "NO")
        let retainedCopy = try package("retained-copy", complete: "YES")
        let duplicate = try package("duplicate", complete: "YES")
        let pending = try package("pending", complete: "NO")
        var first = SavedEpisode(video: video, episode: episode)
        first.path = ready
        first.copies = [duplicate, shared, retainedPending, retainedCopy]
        var keep = row(video, "第2集")
        keep.path = shared
        keep.pendingPath = retainedPending
        keep.copies = [retainedCopy]
        var partial = row(video, "第3集")
        partial.pendingPath = pending
        var failed = row(video, "第4集")
        failed.error = "下载中断"
        failed.pendingPath = try package("aborted", complete: "NO")
        var direct = row(video, "第5集")
        let file = "Library/Application Support/Offline/" + direct.id + ".mp4"
        let location = root.appendingPathComponent(file)
        try fm.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0, 1, 2]).write(to: location)
        direct.path = file
        var sharedDirect = row(video, "第7集")
        sharedDirect.path = file
        let pair = [direct, sharedDirect]
        let keepDirect = index.removing(ids: [direct.id], from: pair)
        precondition(keepDirect.remaining.count == 1 && media.file(file) != nil)
        let batch = [first, keep, partial, failed, direct, sharedDirect]
        index.save(batch)
        let unchanged = index.removing(ids: [], from: batch)
        precondition(unchanged.failed.isEmpty && unchanged.remaining.map(\.id) == batch.map(\.id))
        let selected = index.removing(ids: [first.id, partial.id, direct.id, sharedDirect.id], from: batch)
        precondition(selected.failed.isEmpty && selected.remaining.map(\.id) == [keep.id, failed.id])
        for removed in [ready, duplicate, pending, file] { precondition(media.file(removed) == nil) }
        for kept in [shared, retainedPending, retainedCopy] { precondition(media.file(kept) != nil) }
        precondition(media.file(failed.pendingPath) != nil)
        precondition(index.load().map(\.id) == batch.map(\.id), "The caller owns persistence")

        let errorsOnly = index.removing(ids: [failed.id], from: selected.remaining)
        precondition(errorsOnly.failed.isEmpty && errorsOnly.remaining.map(\.id) == [keep.id])
        precondition(media.file(failed.pendingPath) == nil && media.file(shared) != nil)
        var secondOwner = row(video, "第6集")
        secondOwner.pendingPath = shared
        let all = index.removing(ids: [keep.id, secondOwner.id], from: errorsOnly.remaining + [secondOwner])
        precondition(all.remaining.isEmpty && all.failed.isEmpty)
        for removed in [shared, retainedPending, retainedCopy] { precondition(media.file(removed) == nil) }
        print("Download batch removal passed: selection, failed rows, shared assets and complete cleanup")
    }

    private static func row(_ video: Video, _ label: String) -> SavedEpisode {
        let url = URL(string: "https://example.invalid/\(UUID().uuidString).m3u8")!
        return SavedEpisode(video: video, episode: Episode(name: label, url: url))
    }

    private static func checkCompletedGroups(_ index: DownloadIndex, video: Video,
                                             package: (String) throws -> String) throws {
        func work(_ id: String, _ title: String, year: String = "2026", version: String = "") -> Video {
            Video(source: Source.all[1], vodID: id, title: title, year: year, remarks: "", version: version)
        }
        func saved(_ work: Video, _ label: String) throws -> SavedEpisode {
            var item = row(work, label)
            item.path = try package(item.id)
            item.progress = 1
            return item
        }
        let first = try saved(work("other", "示 例（2026）", year: "2026年"), "EP001")
        let second = try saved(video, "第二集")
        let tenth = try saved(video, "第10集")
        let nextSeason = try saved(work("s2", "示例 第二季"), "第01集")
        let remake = try saved(work("remake", "示例", year: "2021"), "第01集")
        let edition = try saved(work("dub", "示例", version: "粤语"), "第01集")
        let film = try saved(work("film", "同名电影"), "正片")
        let otherFilm = try saved(work("film2", "同名电影"), "HD")
        let standalone = try saved(work("one", "独立作品"), "完整版")
        let pending = SavedEpisode.queued(video: video, episode: row(video, "第3集").episode)
        var failed = row(video, "第4集")
        failed.error = "下载中断"
        var checking = row(video, "第5集")
        checking.verifyOnly = true
        let unfinished = [pending, failed, checking]
        precondition(DownloadGroup.completed(unfinished).isEmpty)

        // Interleave titles, sources and episode numbers in newest-first storage order.
        let all = unfinished + [film, tenth, nextSeason, first, otherFilm, remake, second, edition, standalone]
        index.save(all)
        let groups = DownloadGroup.completed(index.load())
        let expected = [[film.id], [first.id, second.id, tenth.id], [nextSeason.id],
                        [otherFilm.id], [remake.id], [edition.id], [standalone.id]]
        precondition(groups.map { $0.rows.map(\.id) } == expected)
        precondition(groups.map(\.isSeries) == [false, true, true, false, true, true, false])
        precondition(Set(groups.map(\.id)).count == groups.count)
        precondition(index.load().map(\.id) == all.map(\.id))
        let alternateFirst = try saved(video, "第01集")
        let duplicates = DownloadGroup.completed([first, alternateFirst])
        precondition(duplicates.count == 1 && duplicates[0].rows.count == 2)
        precondition(Set(duplicates[0].rows.map(\.id)) == [first.id, alternateFirst.id])

        let playback = DownloadGroup.playbackRows(for: first, in: all + [alternateFirst])
        precondition(playback.map(\.id) == [first.id, second.id, tenth.id])
        let playlist = playback.map(\.episode)
        precondition(EpisodeQueue(first.episode, in: playlist, localOnly: true).autoplayNext == second.episode)
        precondition(EpisodeQueue(second.episode, in: playlist, localOnly: true).autoplayNext == nil)
        precondition(DownloadGroup.playbackRows(for: film, in: all).map(\.id) == [film.id])
        let seasonOne = try saved(video, "S01E02")
        let seasonTwo = try saved(video, "S02E01")
        let earlier = try saved(video, "S01E01")
        let seasons = DownloadGroup.completed([seasonOne, seasonTwo, earlier])
        precondition(seasons.map { $0.rows.map(\.id) } == [[earlier.id, seasonOne.id], [seasonTwo.id]])
        let up = try saved(video, "第3集上")
        let down = try saved(video, "第3集下")
        let withParts = DownloadGroup.completed([tenth, down, second, up])
        precondition(withParts.first?.rows.map(\.id) == [second.id, up.id, down.id, tenth.id])

        // Deleting the newest episode must not lose the open series or renumber gaps.
        let single = index.removing(ids: [tenth.id], from: all)
        precondition(single.failed.isEmpty && index.media.file(tenth.path) == nil)
        let remainingGroups = DownloadGroup.completed(single.remaining)
        guard let series = remainingGroups.first(where: { $0.id == groups[1].id }) else {
            preconditionFailure("Series identity changed when removing an episode")
        }
        precondition(series.rows.map(\.id) == [first.id, second.id])
        let snapshot = Set(series.rows.map(\.id))
        let justFinished = try saved(video, "第6集")
        let whole = index.removing(ids: snapshot, from: [justFinished] + single.remaining)
        precondition(whole.failed.isEmpty)
        let untouched = [justFinished] + unfinished + [film, nextSeason, otherFilm, remake, edition, standalone]
        precondition(whole.remaining.map(\.id) == untouched.map(\.id))
        for item in [first, second] { precondition(index.media.file(item.path) == nil) }
        for item in untouched where item.path != nil { precondition(index.media.file(item.path) != nil) }
        print("Completed download groups passed: legacy rows, order, movies, editions, filters and scoped removal")
    }

    private static func checkTransferGroups(_ index: DownloadIndex, video: Video,
                                            package: (String) throws -> String) throws {
        let now = Date(timeIntervalSinceReferenceDate: 5_000)
        let alternate = Video(source: Source.all[1], vodID: "alternate", title: "示 例（2026）",
                              year: "2026年", remarks: "", version: "")
        let movie = Video(source: Source.all[1], vodID: "movie", title: "电影",
                          year: "2026", remarks: "", version: "")
        let film = SavedEpisode.queued(video: movie, episode: row(movie, "正片").episode)
        var first = row(alternate, "EP001")
        first.lastActivity = now
        var tenth = row(video, "第10集")
        tenth.lastActivity = now.addingTimeInterval(-14)
        var second = SavedEpisode.queued(video: video, episode: row(video, "第二集").episode)
        second.queuePosition = 1
        var failed = row(video, "第3集")
        failed.error = "下载中断"
        var checking = row(video, "第4集")
        checking.verifyOnly = true
        var completed = row(video, "第5集")
        completed.path = try package(completed.id)
        let all = [film, tenth, checking, completed, failed, second, first]
        let groups = DownloadGroup.transfers(all)
        precondition(groups.count == 2 && groups[0].isSeries && !groups[1].isSeries)
        let series = groups[0]
        precondition(series.id == DownloadGroup.completed(all).first?.id)
        precondition(series.rows.map(\.id) == [first.id, second.id, failed.id, checking.id, tenth.id])
        precondition(groups[1].rows.map(\.id) == [film.id])
        precondition(DownloadGroup.transfers([completed]).isEmpty)

        let speeds = [first.id: 600_000.0, tenth.id: 900_000.0]
        func rate(_ id: String) -> Double? { speeds[id] ?? 8_000_000 }
        precondition(Set(series.activeRows.map(\.id)) == [first.id, tenth.id])
        precondition(series.transferTitle(at: now) == "正在下载 第 1、10 集")
        precondition(series.remainingSummary == "1 集排队 · 1 集失败 · 1 集待核验")
        precondition(series.transferTitle(at: now.addingTimeInterval(15)) == "第 1、10 集 · 等待数据")
        precondition(series.speedLabel(at: now, rate: rate) == "1.5 MB/s")
        precondition(series.speedLabel(at: now, rate: { _ in nil }) == "测速中…")
        precondition(series.speedLabel(at: now.addingTimeInterval(1), rate: rate) == "600 KB/s")
        precondition(series.speedLabel(at: now.addingTimeInterval(15), rate: rate) == "0 KB/s")
        precondition(groups[1].activeRows.isEmpty && groups[1].speedLabel(at: now, rate: rate) == nil)

        // A completion between selecting and confirming must be excluded from
        // both selection scopes. New rows must not be included automatically.
        let selectedFolder = Set(series.rows.map(\.id))
        let selectedItems: Set<String> = [first.id, failed.id]
        first.path = try package(first.id)
        let added = row(video, "第6集")
        let current = [added, film, tenth, checking, completed, failed, second, first]
        let refreshed = DownloadGroup.transfers(current)
        let outside = Set(refreshed.flatMap { $0.rows.map(\.id) })
        guard let folder = refreshed.first(where: { $0.id == series.id }) else {
            preconditionFailure("Series identity changed during transfer")
        }
        let inside = Set(folder.rows.map(\.id))
        let batch = selectedFolder.intersection(outside)
        let individual = selectedItems.intersection(inside)
        precondition(batch == [second.id, failed.id, checking.id, tenth.id])
        precondition(individual == [failed.id])
        precondition(DownloadGroup.completed(current).first?.rows.map(\.id) == [first.id, completed.id])
        let removal = index.removing(ids: batch, from: current)
        precondition(removal.failed.isEmpty)
        precondition(removal.remaining.map(\.id) == [added.id, film.id, completed.id, first.id])
        precondition(index.media.file(first.path) != nil && index.media.file(completed.path) != nil)
        print("Transfer groups passed: active first, folder speeds, queued film and completion during selection")
    }

    private static func checkProgress(_ index: DownloadIndex, video: Video) {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var download = row(video, "第1集")
        precondition(!download.isStalled(at: at(100)))
        download.lastActivity = start
        precondition(download.status(at: at(59)) == "等待下载")
        precondition(download.isStalled(at: at(60)) && download.error == nil)
        precondition(download.recordTransfer(0.001, at: at(61)))
        precondition(download.status(at: at(61)) == "下载中 <1%")
        precondition(!download.recordTransfer(0.002, at: at(62)))
        precondition(download.recordTransfer(0.01, at: at(63)))
        precondition(download.status(at: at(63)) == "下载中 1%")
        precondition(!download.recordTransfer(0.009, at: at(68)) && download.progress == 0.01)
        precondition(!download.recordTransfer(0.01, at: at(69)) && download.lastActivity == at(63))
        precondition(download.isStalled(at: at(128)) && download.error == nil)
        precondition(index.retryCandidates(ids: [download.id], from: [download]).isEmpty)
        precondition(download.recordTransfer(1.1, at: at(129)))
        precondition(download.status(at: at(129)) == "下载中 99%")

        let replacement = row(video, "EP001").episode
        let unrelated = row(video, "第2集").episode
        var expired = download
        expired.error = "片源请求失败（HTTP 404），可重试或换源"
        precondition(expired.needsNewAddress && !download.needsNewAddress)
        let refreshed = download.refreshedEpisode(in: [unrelated, replacement])
        precondition(refreshed.url == replacement.url && refreshed.name == download.episode.name)
        precondition(download.refreshedEpisode(in: [unrelated]) == download.episode)
        precondition(download.refreshedEpisode(in: [replacement, replacement]) == download.episode)

        var unknown = row(video, "第2集")
        precondition(!unknown.recordTransfer(.nan, at: start))
        precondition(unknown.recordTransfer(nil, at: start) && unknown.progress == 0)
        precondition(unknown.status(at: start) == "下载中")
        precondition(!unknown.recordTransfer(nil, at: at(1)))
        precondition(unknown.recordTransfer(nil, at: at(5)))
        index.save([unknown])
        let restored = index.load()[0]
        precondition(restored.receivedData == true && restored.lastActivity == at(5))
        precondition(unknown.recordTransfer(0.002, at: at(6)))
        unknown.verifyOnly = true
        precondition(!unknown.isStalled(at: at(90)) && !unknown.recordTransfer(nil, at: at(90)))
        unknown.verifyOnly = nil
        unknown.error = "下载中断"
        precondition(!unknown.isStalled(at: at(90)) && unknown.status(at: at(90)) == "下载中断")
        download.path = "Library/completed.movpkg"
        precondition(!download.isStalled(at: at(200)) && download.status(at: at(200)) == "已下载")
        print("Download activity passed: first bytes, unknown length, progress throttling, stall and recovery")
    }

    private static func checkQueue(_ index: DownloadIndex, video: Video) {
        let start = Date(timeIntervalSinceReferenceDate: 2000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var a = row(video, "1")
        var b = row(video, "2")
        var c = SavedEpisode.queued(video: video, episode: row(video, "3").episode)
        let d = SavedEpisode.queued(video: video, episode: row(video, "4").episode)
        a.lastActivity = start
        b.lastActivity = start
        c.queuePosition = 1
        let available: Set<String> = [a.id, b.id]
        func plan(_ now: Date, priority: String? = nil) -> TransferPlan {
            TransferPlan([d,c,b,a], available: available, now: now, preferred: priority)
        }
        precondition(plan(at(1)).running == [a.id,b.id])
        precondition(plan(at(1)).waiting == [c.id,d.id])
        precondition(plan(at(1), priority: d.id).running == [d.id,a.id])
        precondition(!c.isStalled(at: at(500)) && c.status(at: at(500)).contains("排队"))
        precondition(!c.recordTransfer(nil, bytes: 900, at: at(1)))
        precondition(a.recordTransfer(nil, bytes: 3_000_000, at: at(58)))
        precondition(!a.recordTransfer(nil, bytes: 3_000_000, at: at(70)))
        precondition(a.lastActivity == at(58))
        precondition(plan(at(70)).running == [a.id,c.id])
        precondition(plan(at(70)).waiting == [d.id,b.id])
        precondition(plan(at(150)).running == [c.id,d.id])
        index.save([d,c,b,a])
        let restored = index.load()
        precondition(restored[1].queued && restored[1].awaitingStart == true)
        precondition(restored[3].downloadedBytes == 3_000_000)
        precondition(index.retryCandidates(ids: [d.id,c.id], from: restored).isEmpty)
        a.path = "ready"
        b.error = "failed"
        precondition(plan(at(59)).running == [c.id,d.id])
        precondition(plan(at(59)).waiting.isEmpty)

        var lost = row(video, "5")
        lost.error = "下载中断"
        lost.lastActivity = at(20)
        precondition(lost.canRecover(at: at(300)) && !lost.canRecover(at: at(8000)))
        precondition(lost.recovery(from: nil)?.awaitingStart == true)
        lost.progress = 0.3
        precondition(lost.recovery(from: nil) == nil)
        let sample = LocalMedia.TransferSample(path: "Library/held.movpkg", bytes: 180_000_000, modified: at(50))
        var held = lost.recovery(from: sample)!
        precondition(held.id != lost.id && held.pendingPath == sample.path && held.downloadedBytes == sample.bytes)
        precondition(held.progress == 0.3 && held.queued && held.recovering == true)
        held.error = "下载中断"
        precondition(!held.canRecover(at: at(200)))
        lost.error = "已取消"
        precondition(!lost.canRecover(at: at(300)) && lost.recovery(from: sample) == nil)
        lost.error = "下载中断"
        lost.path = "saved"
        precondition(!lost.canRecover(at: at(300)) && lost.recovery(from: sample) == nil)
        print("Interrupted HLS recovery passed: match, byte baseline, no silent restart, single attempt")

        var rate = TransferRate()
        rate.sample(100_000_000, at: start)
        precondition(rate.bytesPerSecond(at: start) == nil)
        rate.sample(103_000_000, at: at(3))
        precondition(rate.bytesPerSecond(at: at(4)) == 1_000_000)
        precondition(TransferRate.label(1_000_000) == "1.0 MB/s" && TransferRate.label(600_000) == "600 KB/s")
        precondition(rate.bytesPerSecond(at: at(19)) == nil)
        rate.sample(103_000_000, at: at(19))
        rate.sample(103_000_000, at: at(22))
        precondition(rate.bytesPerSecond(at: at(22)) == 0)
        rate.sample(4_000, at: at(25))
        precondition(rate.bytesPerSecond(at: at(26)) == nil)
        print("Transfer queue passed: two slots, priority, turnover, persisted queue, speed baselines")
    }

    private static func checkStates(_ index: DownloadIndex, video: Video, episode: Episode, path: String) {
        let alternate = Video(source: Source.all[1], vodID: "other", title: "示 例（2026）",
                              year: "2026年", remarks: "", version: "")
        let season = Video(source: Source.all[2], vodID: "second", title: "示例 第二季",
                           year: "2026", remarks: "", version: "")
        let remake = Video(source: Source.all[2], vodID: "remake", title: "示例",
                           year: "2021", remarks: "", version: "")
        var ready = SavedEpisode(video: video, episode: episode)
        ready.path = path
        ready.progress = 1
        var renamed = row(alternate, "EP001")
        renamed.error = "下载中断"
        let active = row(alternate, "第一集")
        var downloading = row(video, "第2集")
        downloading.progress = 0.42
        let waiting = row(video, "第3集")
        var verify = row(video, "第4集")
        verify.error = "待核验"
        verify.verifyOnly = true
        var failed = row(video, "第5集")
        failed.error = "下载中断"
        let key = VideoGroup.bookmarkKey(renamed.episode)
        precondition(key == VideoGroup.bookmarkKey(episode))
        for duplicates in [[renamed, ready, active], [ready, active, renamed], [active, renamed, ready]] {
            let result = index.states(for: alternate, in: duplicates)
            precondition(result.count == 1 && result[key]?.row.id == ready.id)
            precondition(result[key]?.label == "已下载" && result[key]?.canSelect == false)
        }

        let entries = [ready, downloading, waiting, verify, failed, row(season, "第6集"), row(remake, "第7集")]
        let states = index.states(for: alternate, in: entries)
        precondition(states.count == 5)
        for item in [downloading, waiting, verify, failed] {
            let state = states[VideoGroup.bookmarkKey(item.episode)]
            precondition(state?.row.id == item.id && state?.canSelect == (item.id == failed.id))
        }
        precondition(states[VideoGroup.bookmarkKey(downloading.episode)]?.label == "下载中 42%")
        precondition(states[VideoGroup.bookmarkKey(waiting.episode)]?.label == "等待下载")
        precondition(states[VideoGroup.bookmarkKey(verify.episode)]?.label == "待核验")
        let selected = index.states(for: alternate, in: entries, only: renamed.episode)
        precondition(selected.count == 1 && selected[key]?.row.id == ready.id)
        var missing = ready
        missing.path = "Library/never-created.movpkg"
        precondition(index.states(for: alternate, in: [missing])[key]?.canSelect == true)
        precondition(states[VideoGroup.bookmarkKey(row(video, "第1集花絮").episode)] == nil)
        precondition(index.states(for: season, in: [ready]).isEmpty)
        precondition(index.states(for: remake, in: [ready]).isEmpty)
        print("Download states passed: source and label changes, priority, retry, seasons and remakes")

        var duplicate = row(alternate, "EP005")
        duplicate.error = "连接超时"
        var nextSeason = row(season, "第5集")
        nextSeason.error = "下载中断"
        let mixed = [nextSeason, verify, failed, downloading, waiting, duplicate, ready, renamed]
        let allIDs = Set(mixed.map(\.id))
        precondition(index.retryCandidates(ids: [], from: mixed).isEmpty)
        precondition(index.retryCandidates(ids: allIDs, from: mixed).map(\.id) == [nextSeason.id, failed.id])
        precondition(index.retryCandidates(ids: [duplicate.id], from: mixed).map(\.id) == [duplicate.id])
        precondition(index.retryCandidates(ids: [missing.id], from: [missing]).map(\.id) == [missing.id])

        // Re-evaluate the same selection when another source finishes or joins the queue.
        let selection: Set<String> = [renamed.id]
        precondition(index.retryCandidates(ids: selection, from: [renamed]).map(\.id) == [renamed.id])
        precondition(index.retryCandidates(ids: selection, from: [renamed, ready]).isEmpty)
        precondition(index.retryCandidates(ids: selection, from: [row(video, "第1集"), renamed]).isEmpty)
        precondition(index.retryCandidates(ids: selection, from: [failed]).isEmpty)
        renamed.error = nil
        precondition(index.retryCandidates(ids: selection, from: [renamed]).isEmpty)
        print("Download batch retry passed: mixed selection, stale IDs, alternate sources, duplicates and seasons")
    }
}
