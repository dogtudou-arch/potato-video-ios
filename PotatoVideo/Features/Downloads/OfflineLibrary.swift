import AVFoundation
import Combine
import Network
import UIKit
import Foundation

// Both download delegates run on the main queue. Keep system-managed HLS assets in place.
final class OfflineLibrary: NSObject, ObservableObject {
    static let shared = OfflineLibrary()
    private let storage = DownloadIndex()
    private var media: LocalMedia { storage.media }
    @Published private(set) var items = [SavedEpisode]() {
        didSet { transferFolders = nil }
    }
    // One projection shared by the list, the pushed folder and the selection
    // toolbar. Reading the speed every three seconds never re-sorts the rows.
    private var transferFolders: [DownloadGroup]?
    var transferGroups: [DownloadGroup] {
        if let transferFolders { return transferFolders }
        let groups = DownloadGroup.transfers(items)
        transferFolders = groups
        return groups
    }
    @Published var fileError: String?
    private var tasks = [String: URLSessionTask]()
    private var sessionsRestoring = 2
    private var ready = false
    private var timer: Timer?
    private var foreground = true
    private var sampling = false
    private var lastSample = Date.distantPast
    private var lastSave = Date.distantPast
    private var rates = [String: TransferRate]()
    private var completions = [String: () -> Void]()
    private var finishedEvents = Set<String>()
    private let monitor = NWPathMonitor()
    private var checkingRecovery = false
    private var checkedLostTasks = Set<String>()
    private static func configuration(_ id: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: id)
        configuration.isDiscretionary = false
        return configuration
    }

    private lazy var hls = AVAssetDownloadURLSession(configuration: OfflineLibrary.configuration("potato.hls.v1"),
        assetDownloadDelegate: self, delegateQueue: .main)
    private lazy var direct = URLSession(configuration: OfflineLibrary.configuration("potato.media.v1"),
        delegate: self, delegateQueue: .main)

    private override init() {
        super.init()
        items = storage.load()
        restoreExisting()
        reconnectTasks()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.recoverInterrupted() }
        }
        monitor.start(queue: .main)
    }

    // Background sessions survive app relaunch. Match callbacks by the
    // persisted task description before flagging missing tasks for retry.
    private func reconnectTasks() {
        for session: URLSession in [hls, direct] {
            let pending = items.filter { $0.pending && $0.awaitingStart != true && ($0.episode.isPlaylist == (session === hls)) }.map(\.id)
            session.getAllTasks { active in
                DispatchQueue.main.async {
                    for task in active {
                        guard let id = task.taskDescription, self.items.contains(where: { $0.id == id }) else {
                            continue
                        }
                        guard task.state == .running || task.state == .suspended,
                              let i = self.items.firstIndex(where: { $0.id == id }),
                              self.items[i].error == nil || self.items[i].error == "下载中断",
                              self.items[i].path == nil, self.items[i].verifyOnly != true else { continue }
                        self.items[i].error = nil
                        self.tasks[id] = task
                        if self.items[i].lastActivity == nil { self.items[i].lastActivity = Date() }
                        self.items[i].awaitingStart = nil
                    }
                    let lost = pending.filter { id in
                        self.tasks[id] == nil && self.items.contains { $0.id == id && $0.pending }
                    }
                    let packages = !lost.isEmpty && session === self.hls ? self.media.completedPackages() : [:]
                    for id in lost {
                        if !self.reconcile(id, using: packages) { self.fail(id, "下载中断") }
                    }
                    self.sessionsRestoring -= 1
                    if self.sessionsRestoring == 0 {
                        // Identify the actually moving legacy tasks before pausing any
                        // excess transfers from builds which started a whole season.
                        self.sampleFiles(restoring: true)
                    }
                }
            }
        }
    }

    private func persist() {
        storage.save(items)
        lastSave = Date()
    }

    func handleBackgroundSession(_ id: String, _ handler: @escaping () -> Void) {
        completions[id] = handler
        acknowledgeEvents()
    }

    private func acknowledgeEvents() {
        guard ready else { return }
        for key in Array(finishedEvents) {
            guard let handler = completions.removeValue(forKey: key) else { continue }
            finishedEvents.remove(key)
            handler()
        }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        rates.removeAll()
        if active {
            lastSample = .distantPast
            refreshProgress()
            Task { @MainActor in recoverInterrupted() }
        } else {
            timer?.invalidate()
            timer = nil
            persist()
        }
    }

    @MainActor private var canRestoreOnWiFi: Bool {
        let network = monitor.currentPath
        return ready && foreground && UIApplication.shared.applicationState == .active &&
            network.status == .satisfied && network.usesInterfaceType(.wifi) &&
            !network.isExpensive && !network.isConstrained
    }

    // After some in-place upgrades iOS returns only a subset of the old IDs.
    // Check the session again before using a partial package. Do not restart
    // failed, cancelled, stale, previously recovered, or manually removed rows.
    @MainActor private func recoverInterrupted() {
        guard canRestoreOnWiFi, !checkingRecovery else { return }
        let candidates = items.filter { row in
            row.episode.isPlaylist && row.canRecover(at: Date()) &&
                tasks[row.id] == nil && !checkedLostTasks.contains(row.id)
        }
        guard !candidates.isEmpty else { return }
        checkingRecovery = true
        Task { @MainActor in
            defer { checkingRecovery = false }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard canRestoreOnWiFi, UsageWindow.isActive(), await DeviceManagement.shared.canUse() else { return }
            let active = await hls.allTasks.filter { $0.state == .running || $0.state == .suspended }
            let media = self.media
            let (completed, samples) = await Task.detached(priority: .utility) {
                let keys = Set(candidates.map { $0.episode.url.absoluteString })
                var since = [String: Date]()
                var paths = [String: String]()
                for item in candidates {
                    let key = item.episode.url.absoluteString
                    since[key] = item.startedAt
                    paths[key] = item.pendingPath
                }
                return (media.completedPackages(), media.transferSamples(for: keys, since: since, knownPaths: paths))
            }.value
            guard canRestoreOnWiFi else { return }
            var resumed = [SavedEpisode]()
            let selected = Set(retryCandidates(ids: Set(candidates.map(\.id))).map(\.id))
            for candidate in candidates where selected.contains(candidate.id) {
                let id = candidate.id
                checkedLostTasks.insert(id)
                guard let i = items.firstIndex(where: { $0.id == id }), items[i].canRecover(at: Date()),
                      tasks[id] == nil, !reconcile(id, using: completed) else { continue }
                if let task = active.first(where: { $0.taskDescription == id }) {
                    items[i].error = nil
                    tasks[id] = task
                    continue
                }
                let url = candidate.episode.url
                guard !active.contains(where: { ($0 as? AVAssetDownloadTask)?.urlAsset.url == url }),
                      !items.contains(where: { $0.id != id && $0.pending && $0.episode.url == url }),
                      let row = items[i].recovery(from: samples[url.absoluteString]) else { continue }
                items[i] = row
                resumed.append(row)
            }
            // Try one saved partial and one waiting episode before stale system
            // retries. Do not displace a transfer that is actually receiving data.
            var priority = resumed.sorted { ($0.downloadedBytes ?? 0) > ($1.downloadedBytes ?? 0) }
            if let empty = priority.firstIndex(where: { $0.downloadedBytes == nil }), empty > 1 {
                let firstEmpty = priority.remove(at: empty)
                priority.insert(firstEmpty, at: 1)
            }
            for (rank, row) in priority.enumerated() {
                if let i = items.firstIndex(where: { $0.id == row.id }) {
                    items[i].queuePosition = rank - priority.count
                }
            }
            persist()
            let live = items.filter { $0.pending && !$0.queued }
            let recent = live.contains { $0.receivedData == true && $0.secondsWithoutData(at: Date()) < 15 }
            schedule(preferred: recent ? nil : priority.first?.id)
        }
    }

    func prioritize(_ row: SavedEpisode) {
        guard items.contains(where: { $0.id == row.id && $0.queued }) else { return }
        schedule(preferred: row.id)
    }

    // Keep queued episodes as small persisted records. Previously submitted
    // tasks retain their system ID and data when yielding to another episode.
    private func schedule(preferred: String? = nil) {
        guard ready else { return }
        let now = Date()
        var dirty = false
        var toStart = [URLSessionTask]()
        while true {
            let plan = TransferPlan(items, available: Set(tasks.keys), now: now, preferred: preferred)
            let positions = Dictionary(uniqueKeysWithValues: plan.waiting.enumerated().map { ($0.element, $0.offset + 1) })
            for i in items.indices where items[i].pending {
                let id = items[i].id
                guard let position = positions[id] else { continue }
                if items[i].queuePosition != position {
                    items[i].queuePosition = position
                    dirty = true
                }
                if let task = tasks[id], task.state == .running { task.suspend() }
                rates.removeValue(forKey: id)
            }
            var rejected = false
            for id in plan.running {
                guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
                if items[i].awaitingStart == true {
                    guard prepareTask(for: items[i]) != nil else {
                        items[i].error = "片源不支持下载"
                        items[i].awaitingStart = nil
                        items[i].queuePosition = nil
                        rejected = true
                        dirty = true
                        continue
                    }
                    items[i].awaitingStart = nil
                    if items[i].recovering != true || items[i].pendingPath == nil { items[i].startedAt = now }
                }
                guard let task = tasks[id] else { continue }
                if items[i].queued || task.state == .suspended {
                    items[i].queuePosition = nil
                    items[i].receivedData = false
                    items[i].lastActivity = now
                    dirty = true
                }
                if task.state == .suspended, !toStart.contains(where: { $0 === task }) {
                    task.priority = URLSessionTask.highPriority
                    toStart.append(task)
                }
            }
            if !rejected { break }
        }
        if dirty { persist() }
        for task in toStart where task.state == .suspended { task.resume() }
        if tasks.isEmpty || !foreground {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.refreshProgress() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func speedLabel(for row: SavedEpisode, at now: Date) -> String? {
        TransferRate.summary(for: [row], at: now) { rates[$0]?.bytesPerSecond(at: now) }
    }

    func speedLabel(for group: DownloadGroup, at now: Date) -> String? {
        group.speedLabel(at: now) { rates[$0]?.bytesPerSecond(at: now) }
    }

    func states(for video: Video) -> [String: DownloadEpisodeState] {
        storage.states(for: video, in: items)
    }

    // Switching sources should still play the chosen provider. Only download
    // deduplication spans providers, never the player's offline queue.
    func file(for video: Video, _ ep: Episode) -> URL? {
        let key = VideoGroup.bookmarkKey(ep)
        for row in items where row.video.id == video.id && row.path != nil {
            if VideoGroup.bookmarkKey(row.episode) == key, let file = row.file { return file }
        }
        return nil
    }

    @MainActor @discardableResult
    func enqueue(_ video: Video, _ ep: Episode) async -> Bool {
        let result = await enqueue(video, episodes: [ep])
        return result.added > 0
    }

    // One permission check and one local package scan for the whole selection.
    // Read current rows only after suspension so overlapping taps cannot queue duplicates.
    @MainActor func enqueue(_ video: Video, episodes: [Episode]) async -> (added: Int, failed: Int) {
        guard !episodes.isEmpty, UsageWindow.isActive(), await DeviceManagement.shared.canUse() else {
            return (0, episodes.count)
        }
        let packages = await packageIndex(for: episodes)
        let existing = states(for: video)
        var seen = Set<String>()
        var added = 0
        var failed = 0
        for ep in episodes {
            let key = VideoGroup.bookmarkKey(ep)
            guard seen.insert(key).inserted else { continue }
            if let state = existing[key] {
                let old = state.row
                switch state.kind {
                case .saved, .queued: continue
                case .verify:
                    if !reconcile(old.id, using: packages) {
                        fileError = "还没有识别到完整的本机文件，未重新下载。请稍后再检查。"
                        failed += 1
                    }
                    continue
                case .retry:
                    if reconcile(old.id, using: packages) { continue }
                    if old.video.id == video.id {
                        remove(old)
                        guard !items.contains(where: { $0.id == old.id }) else {
                            failed += 1
                            continue
                        }
                    }
                }
            }
            let row = SavedEpisode.queued(video: video, episode: ep)
            items.insert(row, at: 0)
            if ep.isPlaylist && reconcile(row.id, using: packages) { continue }
            added += 1
        }
        if added > 0 { persist(); schedule() }
        return (added, failed)
    }

    private func packageIndex(for episodes: [Episode]) async -> [String: [String]] {
        guard episodes.contains(where: { $0.isPlaylist }) else { return [:] }
        let media = storage.media
        return await Task.detached(priority: .userInitiated) { media.completedPackages() }.value
    }

    private func prepareTask(for row: SavedEpisode) -> URLSessionTask? {
        let ep = row.episode
        let task: URLSessionTask?
        if ep.isPlaylist {
            let asset: AVURLAsset
            if row.recovering == true {
                var url = ep.url
                if let path = row.pendingPath {
                    guard let partial = media.file(path) else { return nil }
                    url = partial
                }
                asset = AVURLAsset(url: url, options: [AVURLAssetAllowsCellularAccessKey: false,
                                                       AVURLAssetAllowsExpensiveNetworkAccessKey: false,
                                                       AVURLAssetAllowsConstrainedNetworkAccessKey: false])
            } else {
                asset = AVURLAsset(url: ep.url)
            }
            let config = AVAssetDownloadConfiguration(asset: asset, title: row.video.title + " " + ep.name)
            task = hls.makeAssetDownloadTask(downloadConfiguration: config)
        } else {
            task = direct.downloadTask(with: ep.url)
        }
        guard let task else { return nil }
        task.taskDescription = row.id
        if tasks.count < 2 { task.priority = URLSessionTask.highPriority }
        tasks[row.id] = task
        return task
    }

    func retryCandidates(ids: Set<String>) -> [SavedEpisode] {
        storage.retryCandidates(ids: ids, from: items).filter { tasks[$0.id] == nil }
    }

    @MainActor func retry(ids: Set<String>) async -> Bool {
        guard !ids.isEmpty, UsageWindow.isActive(), await DeviceManagement.shared.canUse() else { return false }
        // Authorization can suspend. Re-read the selected rows and scan the
        // system HLS library only once, even for a full season of retries.
        let selected = retryCandidates(ids: ids)
        var updates = [String: [Episode]]()
        for item in selected where item.needsNewAddress && updates[item.video.id] == nil {
            updates[item.video.id] = (try? await VideoAPI.episodes(for: item.video)) ?? []
        }
        let packages = await packageIndex(for: selected.map(\.episode) + updates.values.flatMap { $0 })
        let candidates = retryCandidates(ids: ids)
        for old in candidates {
            guard let i = items.firstIndex(where: { $0.id == old.id }),
                  !reconcile(old.id, using: packages) else { continue }
            // Keep the position, but give callbacks from the old task no
            // way to overwrite the new transfer's progress or completion.
            let ep = old.refreshedEpisode(in: updates[old.video.id] ?? [])
            let row = SavedEpisode.queued(video: old.video, episode: ep)
            if ep.url != old.episode.url, packages[ep.url.absoluteString] != nil {
                items[i] = row
                if reconcile(row.id, using: packages) { continue }
                items[i] = old
            }
            do {
                try storage.deleteFiles([old.pendingPath].compactMap { $0 } + (old.copies ?? []),
                                        owner: old.id, rows: items)
            } catch {
                items[i].error = "未能清理之前的下载，请稍后重试"
                continue
            }
            items[i] = row
        }
        persist()
        schedule()
        return true
    }

    // The system may still be retrying a task. Recheck the original ID and
    // its activity after fetching the playlist, before replacing anything.
    @MainActor func reconnect(_ selected: SavedEpisode) async {
        guard selected.isStalled(at: Date()), UsageWindow.isActive(),
              await DeviceManagement.shared.canUse() else { return }
        let list = (try? await VideoAPI.episodes(for: selected.video)) ?? []
        let episode = selected.refreshedEpisode(in: list)
        let packages = await packageIndex(for: [selected.episode, episode])
        refreshProgress()
        guard let i = items.firstIndex(where: { $0.id == selected.id }),
              items[i].isStalled(at: Date()), items[i].lastActivity == selected.lastActivity,
              let old = tasks[selected.id], old.state == .running || old.state == .suspended,
              !reconcile(selected.id, using: packages) else { return }
        var replacement = SavedEpisode(video: selected.video, episode: episode, lastActivity: Date())
        replacement.startedAt = replacement.lastActivity
        // A refreshed URL can point to an already finished local package.
        if let path = packages[episode.url.absoluteString]?.first(where: { media.file($0) != nil }) {
            var saved = replacement
            saved.path = path
            saved.progress = 1
            items[i] = saved
            persist()
            tasks.removeValue(forKey: selected.id)?.cancel()
            schedule()
            return
        }
        // A refresh frequently returns the very same playlist. Avoid throwing
        // away partial data or accumulating another identical .movpkg on disk.
        if episode.url == selected.episode.url {
            if old.state == .running { old.suspend() }
            schedule(preferred: selected.id)
            fileError = "片源地址没有变化，已保留原任务并优先继续下载。"
            return
        }
        guard let task = prepareTask(for: replacement) else {
            fileError = "暂时无法重新连接，已保留原下载任务。"
            return
        }
        items[i] = replacement
        persist()
        tasks.removeValue(forKey: selected.id)?.cancel()
        task.priority = URLSessionTask.highPriority
        task.resume()
        schedule()
    }

    @discardableResult
    func reconcile(_ id: String, using index: [String: [String]]? = nil) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].episode.isPlaylist else { return false }
        let item = items[i]
        if item.file != nil { return true }
        let candidates = [item.path].compactMap { $0 } + (item.copies ?? [])
        var paths = candidates.compactMap { media.file($0) }.compactMap(media.relative)
        if let pending = item.pendingPath, let file = media.file(pending),
           AVURLAsset(url: file).assetCache?.isPlayableOffline == true { paths.append(pending) }
        let matches = (index ?? media.completedPackages())[item.episode.url.absoluteString] ?? []
        for path in matches.sorted() where !paths.contains(path) { paths.append(path) }
        guard let first = paths.first else { return false }
        items[i].path = first
        items[i].copies = Array(paths.dropFirst())
        items[i].pendingPath = nil
        items[i].error = nil
        items[i].progress = 1
        persist()
        return true
    }

    func restoreExisting() {
        let ids = items.filter { $0.episode.isPlaylist && $0.file == nil && tasks[$0.id] == nil }.map(\.id)
        if ids.isEmpty { return }
        let index = media.completedPackages()
        for id in ids { reconcile(id, using: index) }
    }

    func removeCopies(_ row: SavedEpisode) {
        guard let i = items.firstIndex(where: { $0.id == row.id }),
              let keep = items[i].path, items[i].file != nil else { return }
        do {
            try storage.deleteFiles((items[i].copies ?? []).filter { $0 != keep }, owner: row.id, rows: items)
            items[i].copies = nil
            persist()
        } catch { fileError = "清理失败，已保留主文件。" }
    }

    func remove(_ row: SavedEpisode) {
        remove(ids: [row.id])
    }

    @discardableResult
    func remove(ids: Set<String>) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        for id in ids { tasks.removeValue(forKey: id)?.cancel() }
        let deletion = storage.removing(ids: ids, from: items)
        items = deletion.remaining
        persist()
        schedule()
        if !deletion.failed.isEmpty {
            fileError = "有 \(deletion.failed.count) 项未能删除，已保留记录，请稍后重试。"
        }
        return deletion.failed
    }

    private func fail(_ id: String, _ message: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].file == nil else { return }
        items[i].error = message
        persist()
    }

    private func finish(_ task: URLSessionTask, _ url: URL) {
        guard let i = items.firstIndex(where: { $0.id == task.taskDescription }),
              let path = media.relative(url), media.file(path) != nil else { return }
        items[i].error = nil
        items[i].pendingPath = nil
        items[i].path = path
        items[i].progress = 1
        persist()
    }

    private func update(_ task: URLSessionTask, _ fraction: Double?, bytes: Int64? = nil) {
        guard let i = items.firstIndex(where: { $0.id == task.taskDescription }) else { return }
        var row = items[i]
        if row.recordTransfer(fraction, bytes: bytes, at: Date()) { items[i] = row }
    }

    // Progress for HLS is time-based. On some streams iOS writes fragments
    // long before reporting the first range or a meaningful byte count.
    func refreshProgress() {
        guard ready, foreground else { return }
        for task in tasks.values where task.state == .running {
            let fraction = task.progress.fractionCompleted
            let bytes = max(task.countOfBytesReceived, 0)
            update(task, fraction, bytes: bytes)
        }
        if Date().timeIntervalSince(lastSample) >= 5 {
            sampleFiles(restoring: false)
        } else if !sampling {
            refreshRates()
            schedule()
        }
    }

    private func sampleFiles(restoring: Bool) {
        guard !sampling else { return }
        let targets = items.filter {
            $0.pending && $0.episode.isPlaylist && tasks[$0.id] != nil && (restoring || !$0.queued)
        }
        guard !targets.isEmpty else { finishSampling(restoring: restoring); return }
        sampling = true
        lastSample = Date()
        let media = storage.media
        DispatchQueue.global(qos: .utility).async {
            var since = [String: Date]()
            var known = [String: String]()
            let urls = Set(targets.map { $0.episode.url.absoluteString })
            for row in targets {
                let key = row.episode.url.absoluteString
                since[key] = row.startedAt
                known[key] = row.pendingPath
            }
            let samples = media.transferSamples(for: urls, since: since, knownPaths: known)
            DispatchQueue.main.async {
                for target in targets {
                    guard let sample = samples[target.episode.url.absoluteString],
                          let i = self.items.firstIndex(where: { $0.id == target.id }),
                          self.items[i].pending, self.tasks[target.id] != nil else { continue }
                    var row = self.items[i]
                    if row.recordTransfer(nil, bytes: sample.bytes, at: min(sample.modified, Date())) {
                        self.items[i] = row
                    }
                }
                self.finishSampling(restoring: restoring)
            }
        }
    }

    private func finishSampling(restoring: Bool) {
        sampling = false
        ready = true
        refreshRates()
        schedule()
        if restoring { Task { @MainActor in recoverInterrupted() } }
        if restoring || (!tasks.isEmpty && Date().timeIntervalSince(lastSave) >= 15) { persist() }
        acknowledgeEvents()
    }

    private func refreshRates() {
        let now = Date()
        for row in items where row.pending && !row.queued && tasks[row.id]?.state == .running {
            if let count = row.downloadedBytes { rates[row.id, default: TransferRate()].sample(count, at: now) }
        }
        rates = rates.filter { tasks[$0.key] != nil }
    }
}

extension OfflineLibrary: AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        finishedEvents.insert(identifier)
        acknowledgeEvents()
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        guard let i = items.firstIndex(where: { $0.id == assetDownloadTask.taskDescription }),
              items[i].path == nil else { return }
        items[i].pendingPath = media.relative(location)
        persist()
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        // Cancellation may also supply a partial destination. Commit only
        // after didCompleteWithError has validated the outcome.
        urlSession(session, assetDownloadTask: assetDownloadTask, willDownloadTo: location)
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange,
                    totalTimeRangesLoaded ranges: [NSValue], timeRangeExpectedToLoad expected: CMTimeRange) {
        let seconds = ranges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let duration = expected.duration.seconds
        guard seconds > 0 || timeRange.duration.seconds > 0 else { return }
        let loaded = seconds > 0 ? seconds : timeRange.duration.seconds
        update(assetDownloadTask, duration.isFinite && duration > 0 ? loaded / duration : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard total > 0 || bytesWritten > 0 else { return }
        update(downloadTask, expected > 0 ? Double(total) / Double(expected) : nil, bytes: total)
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = task.taskDescription, items.contains(where: { $0.id == id }),
              let uuid = UUID(uuidString: id),
              let response = task.response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              !(response.mimeType ?? "").hasPrefix("text/"), response.mimeType != "application/json" else { return }
        do {
            let file = try media.storeDirect(location, id: uuid, originalURL: task.originalRequest?.url)
            finish(task, file)
        } catch { fail(id, "文件保存失败") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        tasks.removeValue(forKey: id)
        rates.removeValue(forKey: id)
        defer { schedule() }
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].file == nil else { return }
        if items[i].episode.isPlaylist {
            if error == nil, let local = media.file(items[i].pendingPath),
               items[i].recovering != true || AVURLAsset(url: local).assetCache?.isPlayableOffline == true {
                finish(task, local)
                return
            }
            if reconcile(id) { return }
            if error == nil {
                items[i].verifyOnly = true
                fail(id, "传输已完成，待识别本机文件")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.reconcile(id) }
                return
            }
        }
        if items[i].recovering == true, items[i].pendingPath != nil {
            fail(id, "暂时无法续传，已保留分片")
        } else if let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            fail(id, "片源请求失败（HTTP \(status)），可重试或换源")
        } else {
            fail(id, error?.localizedDescription ?? "未收到有效视频文件")
        }
    }
}

private extension Episode {
    var isPlaylist: Bool { url.absoluteString.lowercased().contains(".m3u8") }
}
