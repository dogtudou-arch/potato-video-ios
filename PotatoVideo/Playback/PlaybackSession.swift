import AVFoundation
import Combine

/// Owns the playback lifetime. Views relay inputs, never replace an item or
/// decide whether network playback is allowed. The production adapters live in App.
@MainActor final class PlaybackSession: ObservableObject {
    let transport = PlaybackTransport()
    let presentation = PlayerPresentation()
    let services: PlaybackServices
    let preferences: UserDefaults
    let trimKey: String
    @Published var trim: EpisodeTrim
    @Published var autoplayEnabled: Bool {
        didSet {
            preferences.set(autoplayEnabled, forKey: Option.autoplay)
            if !autoplayEnabled {
                pendingAutoplay = nil
                transport.nextBuffer.reset()
            }
        }
    }
    @Published var sleepMinutes = 0
    @Published var sleepDeadline: Date?
    var needsIntroCheck = false
    var ignoreOutro = false
    var reachedEnd = false
    private var observers = Set<AnyCancellable>()
    private var accessTask: Task<Void, Never>?
    private var lastManagementPoll = Date.distantPast
    private var stopped = false
    var activeScene: Bool { transport.activeScene }
    @Published private(set) var shouldDismiss = false
    @Published var video: Video
    @Published var queue: EpisodeQueue
    @Published var alternatives: [Video]
    @Published var episodeTarget: Episode?
    @Published var sourceError: String?
    @Published var currentTime = 0.0
    @Published var duration = 0.0
    @Published var localURL: URL?
    @Published var seeking = false
    @Published var showLocalHelp = false
    @Published var showSpinner = false
    @Published var bufferedUntil = 0.0
    @Published var reconnecting = false
    @Published var showStreamHelp = false
    var lastQuality = 0
    var lastSaved = Date.distantPast
    var didPlay = false
    var recovery = OfflinePlaybackRecovery()
    var streamRecovery = StreamRecovery()
    var switchTask: Task<Void, Never>?
    var pendingAutoplay: AVPlayerItem?

    var episode: Episode { queue.current }
    var player: AVPlayer? { transport.player }
    var playing: Bool { transport.playing }
    var pendingTarget: Double? { transport.pendingTarget }

    init(video: Video, queue: EpisodeQueue, alternatives: [Video], services: PlaybackServices,
         preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let key = "player.skip-v1." + VideoGroup.containing(video, in: []).id
        trimKey = key
        let values = preferences.array(forKey: key) as? [Int] ?? []
        if values.count == 2 && values.allSatisfy({ (0...300).contains($0) }) {
            trim = EpisodeTrim(intro: values[0], outro: values[1])
        } else {
            trim = EpisodeTrim()
        }
        autoplayEnabled = preferences.object(forKey: Option.autoplay) as? Bool ?? true
        self.video = video
        self.queue = queue
        self.alternatives = alternatives
        self.services = services
        transport.setSpeed(preferences.float(forKey: Option.speed))
        transport.objectWillChange.merge(with: presentation.objectWillChange)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &observers)
    }

    func setActive(_ active: Bool) {
        guard !stopped, activeScene != active else { return }
        transport.setActive(active)
        recovery.suspend()
        streamRecovery.suspend()
        if active {
            if !expireSleepIfNeeded() { resumeAfterSuspension() }
        } else {
            pendingAutoplay = nil
            showSpinner = false
            rememberPosition()
        }
    }

    // A suspension notification may be delivered only after returning to
    // the foreground. It describes an earlier deactivation, not a call in progress.
    func beginInterruption(wasSuspended: Bool = false) {
        guard !stopped, player != nil else { return }
        streamRecovery.suspend()
        recovery.suspend()
        if wasSuspended {
            resumeAfterSuspension()
            return
        }
        rememberPosition()
        transport.beginInterruption()
        showSpinner = false
        presentation.keepVisible()
    }

    func endInterruption(shouldResume: Bool) {
        guard !stopped, transport.interrupted else { return }
        let canResume = shouldResume && (!activeScene || !transport.wantsPlayback || activateAudio())
        transport.endInterruption(shouldResume: canResume)
        if playing { scheduleHide() }
    }

    private func resumeAfterSuspension() {
        guard let player, activeScene else { return }
        guard !transport.interrupted else {
            presentation.keepVisible()
            return
        }
        guard transport.wantsPlayback, !transport.failed, activateAudio() else { return }
        // Keep the same AVPlayerItem, including its loaded ranges and any pending seek.
        if player.timeControlStatus != .playing { transport.play() }
        scheduleHide()
    }

    func activateAudio() -> Bool {
        guard activeScene, !stopped, player != nil else { return false }
        guard services.activateAudio() else {
            if !transport.interrupted { transport.pause() }
            showSpinner = false
            presentation.keepVisible()
            presentation.flash("音频暂不可用，请稍后点播放", duration: 2_000_000_000)
            return false
        }
        presentation.clearHint()
        return true
    }

    func requestDismissal() {
        stop()
        shouldDismiss = true
    }

    func start(download: URL? = nil, onOpen: () -> Void = {}) async {
        guard !stopped, player == nil else { return }
        guard services.isActive() else { requestDismissal(); return }
        let source: URL
        if queue.localOnly {
            guard let url = download, url.isFileURL else {
                services.fileUnavailable()
                requestDismissal()
                return
            }
            source = url
        } else {
            source = services.file(video, episode) ?? episode.url
        }
        // An already enabled device can start its file while verifying with
        // the server. Never grant a new or disabled installation local access.
        let enabled = services.previouslyEnabled()
        if !source.isFileURL || !enabled {
            guard await services.canUse(false) else { requestDismissal(); return }
        }
        guard !Task.isCancelled, !stopped else { return }
        lastManagementPoll = Date()
        services.openAudio()
        let offset = services.offset(video, episode)
        localURL = source.isFileURL ? source : nil
        currentTime = offset
        needsIntroCheck = trim.intro > 0
        transport.open(source, at: offset, trim: trim)
        if queue.localOnly || (queue.episodes.isEmpty && source.isFileURL) {
            queue = EpisodeQueue(episode, in: services.localEpisodes(video), localOnly: true)
        }
        presentation.keepVisible()
        scheduleHide()
        onOpen()
        // History holds a single episode. Begin playback before reloading
        // its episode list, and discard results if a source switch won the race.
        let active = await services.canUse(true)
        guard !Task.isCancelled, !stopped else { return }
        if !active {
            transport.pause()
            requestDismissal()
            return
        }
        let original = video
        if queue.episodes.isEmpty && !queue.localOnly {
            let entries = (try? await services.episodes(original)) ?? []
            guard !Task.isCancelled, !stopped, video.id == original.id, queue.episodes.isEmpty else { return }
            queue = EpisodeQueue(episode, in: entries)
            if reachedEnd && duration > 0 { services.save(video, episode, duration, duration, queue.autoplayNext) }
            playNextIfReady()
        }
    }

    func rememberPosition() {
        guard didPlay, !reachedEnd, !seeking, pendingTarget == nil, !showLocalHelp, !transport.failed,
              let seconds = player?.currentTime().seconds, seconds.isFinite, seconds >= 0 else { return }
        lastSaved = Date()
        services.save(video, episode, seconds, duration, queue.autoplayNext)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        pendingAutoplay = nil
        switchTask?.cancel()
        accessTask?.cancel()
        rememberPosition()
        presentation.stop()
        transport.close()
    }

    func tick() {
        guard !stopped, let player else { return }
        if Date().timeIntervalSince(lastManagementPoll) >= 600 {
            lastManagementPoll = Date()
            accessTask?.cancel()
            accessTask = Task { [weak self, services] in
                let allowed = await services.canUse(true)
                if !allowed && !Task.isCancelled { self?.requestDismissal() }
            }
        }
        guard services.isActive() else { requestDismissal(); return }
        guard !expireSleepIfNeeded(), !transport.switching else { return }
        let seconds = player.currentTime().seconds
        if !seeking, pendingTarget == nil, seconds.isFinite, !transport.failed { currentTime = seconds }
        let length = player.currentItem?.duration.seconds ?? 0
        if length.isFinite && length > 0 && length != duration { duration = length }
        if let item = player.currentItem, checkEpisodeTrim(item, seconds: seconds) { return }
        if reachedEnd { return }
        showSpinner = playing && (pendingTarget != nil || player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        if localURL != nil {
            checkLocalPlayback(seconds: seconds)
        } else {
            checkStream(player)
            guard transport.player === player else { return }
        }
        if playing, player.timeControlStatus == .playing, pendingTarget == nil {
            didPlay = true
            if Date().timeIntervalSince(lastSaved) > 10 { rememberPosition() }
        }
        let pixels = Int(min(player.currentItem?.presentationSize.width ?? 0,
                             player.currentItem?.presentationSize.height ?? 0))
        if pixels > 0 && pixels != lastQuality {
            lastQuality = pixels
            services.recordQuality(video, pixels)
        }
    }
}
