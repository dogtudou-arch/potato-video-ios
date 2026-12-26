import AVFoundation
import Combine
import SwiftUI
import UIKit

private struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer?

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        SourcePreparation.attach(player, to: view.playerLayer)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        SourcePreparation.attach(player, to: view.playerLayer)
    }
}

// Standard fullscreen corners, pointed inward when the playback surface is wide.
private struct OrientationIcon: Shape {
    let collapse: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let size = min(rect.width, rect.height) * 0.31
        for x: CGFloat in [-1, 1] {
            for y: CGFloat in [-1, 1] {
                let inset = collapse ? size : 0
                let corner = CGPoint(x: rect.midX + x * (rect.width / 2 - inset),
                                     y: rect.midY + y * (rect.height / 2 - inset))
                let length = collapse ? size : -size
                path.move(to: CGPoint(x: corner.x + x * length, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + y * length))
            }
        }
        return path
    }
}

// Resolve once per selection, not on every playback clock update.
struct EpisodeQueue {
    let current: Episode
    let episodes: [Episode]
    let previous: Episode?
    let next: Episode?
    let localOnly: Bool

    var autoplayNext: Episode? {
        guard let next, VideoGroup.consecutive(current, next) else { return nil }
        return next
    }

    init(_ current: Episode, in episodes: [Episode], localOnly: Bool = false) {
        self.current = current
        self.episodes = episodes
        self.localOnly = localOnly
        previous = VideoGroup.neighbor(of: current, in: episodes, direction: -1)
        next = VideoGroup.neighbor(of: current, in: episodes, direction: 1)
    }
}

// The movie always occupies the full window. Map the window's cutouts to
// the rotated controls only, so asymmetric safe areas cannot move the movie.
struct PlaybackCanvas {
    let center: CGPoint
    let size: CGSize
    let angle: Double
    let controls: EdgeInsets
    let landscape: Bool

    init(window: CGSize, safe: EdgeInsets, landscape: Bool) {
        self.landscape = landscape
        center = CGPoint(x: window.width / 2, y: window.height / 2)
        if landscape == (window.width > window.height) {
            size = window
            angle = 0
            controls = safe
        } else {
            size = CGSize(width: window.height, height: window.width)
            angle = landscape ? 90 : -90
            controls = landscape
                ? EdgeInsets(top: safe.trailing, leading: safe.top, bottom: safe.leading, trailing: safe.bottom)
                : EdgeInsets(top: safe.leading, leading: safe.bottom, bottom: safe.trailing, trailing: safe.top)
        }
    }
}

struct PlayerScreen: View {
    @State private var video: Video
    @State private var queue: EpisodeQueue
    private var episode: Episode { queue.current }
    @State private var episodeTarget: Episode?
    @State private var pendingAutoplay: AVPlayerItem?
    @State private var alternatives: [Video]
    let download: SavedEpisode?
    let onSwitch: (Video, [Episode], [Video]) -> Void
    @EnvironmentObject private var store: VideoStore
    @State private var pickingSource = false
    @State private var panel: EpisodePanelMode?
    @State private var switchTask: Task<Void, Never>?
    @State private var sourceError: String?

    init(video: Video, episode: Episode, episodes: [Episode] = [], download: SavedEpisode? = nil,
         alternatives: [Video] = [], onSwitch: @escaping (Video, [Episode], [Video]) -> Void = { _, _, _ in }) {
        _video = State(initialValue: video)
        _queue = State(initialValue: EpisodeQueue(episode, in: episodes, localOnly: download != nil))
        _alternatives = State(initialValue: alternatives)
        self.download = download
        self.onSwitch = onSwitch
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var transport = PlaybackTransport()
    private var player: AVPlayer? { transport.player }
    private var playing: Bool { transport.playing }
    private var pendingTarget: Double? { transport.pendingTarget }
    @State private var rotateInPlace = false
    @State private var orientationTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var controlsVisible = true
    @State private var currentTime = 0.0
    @State private var duration = 0.0
    @State private var lastSaved = Date.distantPast
    @State private var didPlay = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var seeking = false
    @State private var seekHint: String?
    @State private var localURL: URL?
    @State private var recovery = OfflinePlaybackRecovery()
    @State private var showLocalHelp = false
    @State private var showSpinner = false
    @State private var streamRecovery = StreamRecovery()
    @State private var bufferedUntil = 0.0
    @State private var showSwitchOverlay = false
    @State private var reconnecting = false
    @State private var showStreamHelp = false
    @State private var lastQuality = 0
    @State private var gestureKind: GestureKind = .none
    @State private var gestureLevel = 0.0
    @State private var startLevel = 0.0
    @State private var hideTask: Task<Void, Never>?
    @State private var hintTask: Task<Void, Never>?
    @State private var lastManagementPoll = Date.distantPast

    private enum GestureKind: Equatable { case none, horizontal, brightness, volume }
    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { safe in
            GeometryReader { viewport in
                let window = viewport.size
                let windowLandscape = window.width > window.height
                let canvas = PlaybackCanvas(window: window, safe: safe.safeAreaInsets,
                                            landscape: windowLandscape != rotateInPlace)
                playbackSurface(canvas)
                    .onChange(of: windowLandscape) { _ in
                        orientationTask?.cancel()
                        orientationTask = nil
                        rotateInPlace = false
                    }
            }
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .task { await start() }
        .alert("切换失败", isPresented: Binding(get: { sourceError != nil },
            set: { if !$0 { sourceError = nil; scheduleHide() } })) {
            Button("好", role: .cancel) {}
        } message: { Text(sourceError ?? "") }
        .onDisappear(perform: stop)
        .onChange(of: scenePhase) { phase in
            recovery.suspend()
            streamRecovery.suspend()
            if phase != .active {
                transport.nextBuffer.reset()
                pendingAutoplay = nil
                rememberPosition()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { event in
            guard let code = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: code) else { return }
            switch type {
            case .began:
                transport.beginInterruption()
                streamRecovery.suspend()
                recovery.suspend()
            case .ended:
                let flags = event.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                transport.endInterruption(shouldResume: AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume))
            @unknown default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
            .receive(on: RunLoop.main)) { event in
            guard let ended = event.object as? AVPlayerItem,
                  transport.consumePlaybackEnd(ended, seeking: seeking) else { return }
            let length = ended.duration.seconds
            if length.isFinite && length > 0 {
                duration = length
                currentTime = length
                LocalLibrary.shared.save(video, episode, length, length)
                lastSaved = Date()
            } else {
                rememberPosition()
            }
            showLocalHelp = false
            showSpinner = false
            resetStreamState()
            controlsVisible = true
            hideTask?.cancel()
            guard scenePhase == .active, !pickingSource else { return }
            // History may still be fetching the list when a nearly finished
            // episode ends. Never carry this intent across a different item.
            pendingAutoplay = ended
            if !queue.episodes.isEmpty || queue.localOnly { playNextIfReady() }
        }
        .onReceive(ticker) { _ in tick() }
    }

    private func playbackSurface(_ canvas: PlaybackCanvas) -> some View {
        let stage = canvas.size
        return VideoSurface(player: player)
            .frame(width: stage.width, height: stage.height, alignment: .center)
            .clipped()
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(TapGesture(count: 2).onEnded { togglePlayback() }
                        .exclusively(before: TapGesture().onEnded { toggleControls() }))
                    .simultaneousGesture(drag(in: stage))
                    .allowsHitTesting(panel == nil && !pickingSource && !transport.switching)

                if controlsVisible && panel == nil {
                    VStack(spacing: 0) {
                        topCurtain
                        Spacer(minLength: 0)
                        bottomCurtain(landscape: canvas.landscape)
                    }
                    .padding(canvas.controls)
                }

                if showStreamHelp && !seeking && !transport.switching && !pickingSource {
                    streamHelp.padding(canvas.controls)
                } else if showLocalHelp && !seeking {
                    localHelp.padding(canvas.controls)
                } else if let seekHint {
                    Text(seekHint)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .background(.black.opacity(0.55), in: Capsule())
                        .allowsHitTesting(false)
                } else if showSpinner && !seeking && localURL == nil && !transport.switching && !pickingSource {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(reconnecting ? "正在重新连接" : "正在缓冲")
                            .font(.subheadline.monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    .background(.black.opacity(0.6), in: Capsule())
                    .allowsHitTesting(false)
                } else if showSpinner && !seeking && localURL != nil {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.25)
                        .padding(24)
                        .background(.black.opacity(0.45), in: Circle())
                        .allowsHitTesting(false)
                }

                if gestureKind == .brightness || gestureKind == .volume {
                    HStack {
                        if gestureKind == .volume { Spacer() }
                        levelHUD
                        if gestureKind == .brightness { Spacer() }
                    }
                    .padding(.horizontal, 28)
                    .allowsHitTesting(false)
                }
                ZStack(alignment: .trailing) {
                    if let panel {
                        Color.black.opacity(0.24)
                            .contentShape(Rectangle())
                            .onTapGesture { closePanel() }
                            .transition(.opacity)
                        PlayerEpisodePanel(mode: panel, video: video, queue: queue,
                                           safe: canvas.controls, close: closePanel)
                            .frame(width: min(stage.width * 0.9, 334 + canvas.controls.trailing),
                                   height: stage.height)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                            .zIndex(1)
                    }
                }
                .zIndex(2)
                if pickingSource {
                    sourceOverlay(in: stage).padding(canvas.controls)
                } else if transport.switching && showSwitchOverlay {
                    Color.black.opacity(0.4).zIndex(3)
                    VStack(spacing: 16) {
                        ProgressView().tint(.white)
                        Text(episodeTarget.map { "正在切换到 " + $0.name } ?? ("正在切换片源 · " + time(currentTime)))
                        Button("取消") { switchTask?.cancel() }.buttonStyle(.bordered)
                    }
                    .foregroundStyle(.white)
                    .zIndex(4)
                }
            }
            .clipped()
            .allowsHitTesting(!transport.switching || showSwitchOverlay)
            .rotationEffect(.degrees(canvas.angle), anchor: .center)
            .position(canvas.center)
    }

    private var topCurtain: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 36, height: 44)
            }
            Text(video.title + " · " + episode.name)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                panelButton(.download, symbol: "arrow.down.to.line")
                panelButton(.favorite, symbol: currentIsSaved ? "star.fill" : "star")
            }
            .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var currentIsSaved: Bool {
        let key = VideoGroup.bookmarkKey(episode)
        return store.folders.contains { folder in
            let keys = folder.markedEpisodeKeys(for: video)
            return keys.isEmpty ? store.contains(video, in: folder.id) : keys.contains(key)
        }
    }

    private func panelButton(_ mode: EpisodePanelMode, symbol: String) -> some View {
        Button {
            hideTask?.cancel()
            hintTask?.cancel()
            seekHint = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.32)) { panel = mode }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(symbol == "star.fill" ? Color.yellow : Color.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(seeking || transport.switching || player == nil)
        .accessibilityLabel(mode.title)
    }

    private func closePanel(_ message: String? = nil) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { panel = nil }
        if let message {
            hintTask?.cancel()
            seekHint = message
            hintTask = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled { seekHint = nil }
            }
        }
        scheduleHide()
    }

    private func sourceOverlay(in stage: CGSize) -> some View {
        let dismissPicker = { pickingSource = false; scheduleHide() }
        return ZStack(alignment: .bottom) {
            Color.black.opacity(0.42).onTapGesture(perform: dismissPicker)
            SourceMenu(video: video, options: alternatives + store.results, discover: true,
                       close: dismissPicker, select: switchSource)
                .frame(maxWidth: 520)
                .frame(height: min(stage.height * 0.9, 460))
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .padding(.bottom, 6)
        }
    }

    @MainActor private func playNextIfReady() {
        guard let ended = pendingAutoplay else { return }
        pendingAutoplay = nil
        guard ended === player?.currentItem, let next = queue.autoplayNext,
              scenePhase == .active, !pickingSource, !transport.interrupted,
              !transport.wantsPlayback, !seeking, pendingTarget == nil else { return }
        transition(to: video, choices: alternatives, newEpisode: next, automatic: true)
    }

    private func episodeButton(_ target: Episode?, symbol: String, label: String) -> some View {
        let enabled = target != nil && player != nil && !seeking && pendingTarget == nil && switchTask == nil
        return Button {
            if let target { transition(to: video, choices: alternatives, newEpisode: target) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.32)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(target?.name ?? "")
    }

    @MainActor private func switchSource(_ choice: Video, _ choices: [Video]) {
        transition(to: choice, choices: choices, newEpisode: nil)
    }

    // A source change keeps the exact position and pause state. An explicit
    // episode change plays the target's own bookmark. Neither replaces the
    // old player until a new item has loaded and reached the requested time.
    @MainActor private func transition(to choice: Video, choices: [Video], newEpisode: Episode?, automatic: Bool = false) {
        guard switchTask == nil, !seeking, let oldTime = transport.beginSwitch(fallback: currentTime) else { return }
        pendingAutoplay = nil
        currentTime = oldTime
        streamRecovery.suspend()
        hideTask?.cancel()
        hintTask?.cancel()
        seekHint = nil
        episodeTarget = newEpisode
        if newEpisode == nil { transport.nextBuffer.reset() }
        // Prevent a spinner flash during an immediate handoff. A slower
        // transition still offers feedback and a cancel action.
        showSwitchOverlay = !automatic
        let overlayDelay = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled && transport.switching { showSwitchOverlay = true }
        }
        rememberPosition()
        switchTask = Task { @MainActor in
            defer {
                overlayDelay.cancel()
                showSwitchOverlay = false
                transport.finishSwitch()
                episodeTarget = nil
                switchTask = nil
                if sourceError == nil && player != nil { scheduleHide() }
            }
            do {
                try Task.checkCancellation()
                let list: [Episode]
                let next: Episode
                let position: Double
                let url: URL
                if let newEpisode {
                    list = queue.episodes
                    next = newEpisode
                    position = LocalLibrary.shared.offset(choice, next)
                    let cached = OfflineLibrary.shared.file(for: choice, next)
                    if queue.localOnly && cached?.isFileURL != true {
                        sourceError = "本集的本地文件不可用，已保留当前剧集。"
                        return
                    }
                    url = cached ?? next.url
                } else {
                    list = try await VideoAPI.episodes(for: choice)
                    try Task.checkCancellation()
                    guard let matched = VideoGroup.matchingEpisode(episode, in: list) else {
                        sourceError = "新片源没有匹配的「\(episode.name)」，已保留原片源和进度。"
                        return
                    }
                    next = matched
                    position = oldTime
                    url = next.url
                }
                let candidate: AVPlayer
                if let warmed = transport.nextBuffer.take(videoID: choice.id, episodeID: next.id,
                                                           url: url, position: position) {
                    candidate = warmed
                } else {
                    candidate = try await SourcePreparation().prepare(url, at: position)
                }
                try Task.checkCancellation()
                guard transport.switching, UsageWindow.isActive(),
                      await DeviceManagement.shared.canUse() else {
                    if !Task.isCancelled { stop(); dismiss() }
                    return
                }
                try Task.checkCancellation()
                if automatic && (scenePhase != .active || transport.interrupted) { return }
                let length = candidate.currentItem?.duration.seconds ?? 0
                queue = EpisodeQueue(next, in: list, localOnly: queue.localOnly)
                video = choice
                alternatives = choices
                localURL = url.isFileURL ? url : nil
                resetStreamState()
                duration = length.isFinite && length > 0 ? length : 0
                lastQuality = 0
                currentTime = position
                didPlay = true
                recovery.suspend()
                showSpinner = false
                showLocalHelp = false
                transport.finishSwitch(with: candidate, playNewEpisode: newEpisode != nil)
                LocalLibrary.shared.save(choice, next, position, duration)
                lastSaved = Date()
                if newEpisode == nil {
                    store.rememberSource(choice, in: VideoGroup.containing(choice, in: choices))
                    onSwitch(choice, list, choices)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let newEpisode {
                    sourceError = "无法播放「\(newEpisode.name)」，已保留当前剧集和进度。"
                } else if case SourcePreparation.Failure.tooShort = error {
                    sourceError = "新片源短于当前进度，已保留原片源。"
                } else {
                    sourceError = "新片源无法加载或定位到 \(time(oldTime))，已保留原片源和进度。"
                }
            }
        }
    }

    private func bottomCurtain(landscape: Bool) -> some View {
        VStack(spacing: 4) {
            BufferedTimeline(value: Binding(
                get: { duration > 0 ? currentTime / duration : 0 },
                set: { currentTime = $0 * duration }
            ), buffered: duration > 0 && localURL == nil ? bufferedUntil / duration : 0,
               onEditingChanged: { editing in
                seeking = editing
                if editing {
                    hideTask?.cancel()
                    transport.nextBuffer.reset()
                } else {
                    seek(to: currentTime)
                    scheduleHide()
                }
            })
            .disabled(duration <= 0 || transport.switching)

            HStack(spacing: 0) {
                if queue.previous != nil || queue.next != nil {
                    episodeButton(queue.previous, symbol: "backward.end.fill", label: "上一集")
                }
                Button(action: togglePlayback) {
                    Image(systemName: showLocalHelp || showStreamHelp ? "arrow.clockwise" : (playing ? "pause.fill" : "play.fill"))
                        .font(.system(size: 20))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showLocalHelp || showStreamHelp ? "重试" : (playing ? "暂停" : "播放"))
                if queue.previous != nil || queue.next != nil {
                    episodeButton(queue.next, symbol: "forward.end.fill", label: "下一集")
                }
                Text(time(currentTime) + " / " + time(duration))
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.leading, 6)
                Spacer(minLength: 0)
                if !queue.localOnly && localURL == nil && player != nil {
                    Button {
                        hideTask?.cancel()
                        pendingAutoplay = nil
                        pickingSource = true
                    } label: {
                        Image(systemName: "square.3.layers.3d")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(seeking || pendingTarget != nil)
                    .accessibilityLabel("切换片源")
                    .accessibilityValue(video.source.name)
                }
                Button {
                    toggleOrientation(landscape: landscape)
                    scheduleHide()
                } label: {
                    OrientationIcon(collapse: landscape)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                        .frame(width: 20, height: 20)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(orientationTask != nil)
                .accessibilityLabel(landscape ? "切换到竖屏" : "切换到横屏")
            }
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }

    private var levelHUD: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.white)
                        .frame(height: geometry.size.height * gestureLevel)
                }
            }
            .frame(width: 7, height: 96)
            Image(systemName: gestureKind == .brightness ? "sun.max.fill" : "speaker.wave.2.fill")
                .font(.system(size: 20))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 18))
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if gestureKind == .none {
                    if abs(dx) > abs(dy) {
                        gestureKind = .horizontal
                    } else {
                        gestureKind = value.startLocation.x < size.width / 2 ? .brightness : .volume
                        startLevel = gestureKind == .brightness
                            ? Double(UIScreen.main.brightness) : Double(player?.volume ?? 1)
                    }
                }
                if gestureKind == .brightness || gestureKind == .volume {
                    let next = min(1, max(0, startLevel - Double(dy / max(1, size.height))))
                    gestureLevel = next
                    if gestureKind == .brightness {
                        UIScreen.main.brightness = CGFloat(next)
                    } else {
                        player?.volume = Float(next)
                    }
                }
            }
            .onEnded { value in
                if gestureKind == .horizontal, abs(value.translation.width) >= 40 {
                    seekBy(value.translation.width > 0 ? 15 : -15)
                }
                if gestureKind == .brightness || gestureKind == .volume {
                    Task {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        gestureKind = .none
                    }
                } else {
                    gestureKind = .none
                }
            }
    }

    private func seekBy(_ seconds: Double) {
        guard let player else { return }
        let limit = duration > 0 ? duration : Double.greatestFiniteMagnitude
        let target = min(limit, max(0, (pendingTarget ?? player.currentTime().seconds) + seconds))
        guard target.isFinite else { return }
        seekHint = seconds > 0 ? "+15s" : "−15s"
        seek(to: target)
        hintTask?.cancel()
        hintTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { seekHint = nil }
        }
    }

    private func seek(to target: Double) {
        pendingAutoplay = nil
        guard target.isFinite else { return }
        if localURL != nil && (showLocalHelp || transport.failed) {
            retryLocal(at: target)
            return
        }
        recovery.suspend()
        resetStreamState()
        currentTime = target
        transport.seek(to: target)
    }

    private var streamHelp: some View {
        VStack(spacing: 12) {
            Text("播放暂时中断，进度已保留").font(.subheadline)
            HStack(spacing: 20) {
                Button("原位重试") { retryStream(manual: true) }
                Button("切换片源") {
                    hideTask?.cancel()
                    pickingSource = true
                }
                .disabled(pendingTarget != nil)
            }
            .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }

    private func resetStreamState() {
        streamRecovery = StreamRecovery()
        showStreamHelp = false
        reconnecting = false
        bufferedUntil = 0
    }

    private func retryStream(manual: Bool) {
        guard localURL == nil, !queue.localOnly, !transport.switching, !transport.interrupted,
              !episode.url.isFileURL, scenePhase == .active, manual || playing else { return }
        if manual { resetStreamState() }
        let position = pendingTarget ?? currentTime
        guard position.isFinite, position >= 0 else { return }
        if didPlay { LocalLibrary.shared.save(video, episode, position, duration) }
        didPlay = false
        currentTime = position
        bufferedUntil = 0
        showStreamHelp = false
        reconnecting = true
        showSpinner = true
        transport.open(episode.url, at: position)
        scheduleHide()
    }

    private func checkStream(_ player: AVPlayer) {
        guard let item = player.currentItem, !queue.localOnly else { return }
        StreamingBuffer.tune(item)
        let position = pendingTarget ?? currentTime
        let bufferedAhead = StreamingBuffer.ahead(item, at: position)
        if !seeking { bufferedUntil = position + bufferedAhead }
        guard playing, !seeking, !pickingSource, scenePhase == .active else {
            streamRecovery.suspend()
            return
        }
        let running = player.timeControlStatus == .playing && pendingTarget == nil && !transport.failed
        if running {
            reconnecting = false
            showStreamHelp = false
            prepareNextIfNeeded(position: position, ahead: bufferedAhead)
        } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate || transport.failed {
            transport.nextBuffer.reset()
        }
        let action = streamRecovery.sample(now: ProcessInfo.processInfo.systemUptime, position: position,
            ahead: bufferedAhead, failed: transport.failed, waiting: !running,
            canResume: pendingTarget == nil && item.status == .readyToPlay)
        switch action {
        case .wait: break
        case .resume: player.playImmediately(atRate: 1)
        case .reconnect: retryStream(manual: false)
        case .offerRetry:
            showStreamHelp = true
            reconnecting = false
            controlsVisible = true
            hideTask?.cancel()
        }
    }

    private func prepareNextIfNeeded(position: Double, ahead: Double) {
        let buffer = transport.nextBuffer
        if buffer.attempted {
            // Avoid repeatedly starting and cancelling around the start threshold.
            if !StreamingBuffer.permitsPreload || (ahead < 5 && duration - position > ahead + 1) {
                buffer.reset()
            }
            return
        }
        guard StreamingBuffer.canPreload(duration: duration, position: position, ahead: ahead),
              let next = queue.autoplayNext, !next.url.isFileURL,
              OfflineLibrary.shared.file(for: video, next) == nil else { return }
        buffer.warm(videoID: video.id, episodeID: next.id, url: next.url,
                    position: LocalLibrary.shared.offset(video, next))
    }

    private var localHelp: some View {
        VStack(spacing: 12) {
            Text(transport.failed ? "本地视频读取失败" : "本地视频仍在加载")
                .font(.headline)
            if let error = (player?.currentItem?.error ?? player?.error) as NSError? {
                Text("\(error.domain) \(error.code)").font(.caption)
            }
            HStack {
                Button("从头播放") { retryLocal(at: 0) }
                Button("从这里重试") { retryLocal(at: currentTime) }
                Button("跳过 15 秒") { retryLocal(at: currentTime + 15) }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
    }

    private func retryLocal(at position: Double) {
        guard let localURL else { return }
        let target = duration > 0 ? min(position, max(0, duration - 1)) : position
        showLocalHelp = false
        recovery.suspend()
        currentTime = target
        didPlay = false
        transport.open(localURL, at: target)
        scheduleHide()
    }

    private func checkLocalPlayback(seconds: Double) {
        guard playing, !seeking, scenePhase == .active else {
            recovery.suspend()
            return
        }
        showLocalHelp = recovery.needsHelp(now: ProcessInfo.processInfo.systemUptime,
                                           position: pendingTarget == nil ? seconds : nil,
                                           failed: transport.failed)
    }

    private func togglePlayback() {
        guard player != nil, !transport.switching, !seeking,
              !pickingSource, panel == nil, !transport.interrupted else { return }
        pendingAutoplay = nil
        if localURL == nil && (showStreamHelp || transport.failed) {
            retryStream(manual: true)
        } else if showLocalHelp || (localURL != nil && transport.failed) {
            retryLocal(at: currentTime)
        } else if playing {
            streamRecovery.suspend()
            transport.pause()
            showSpinner = false
            controlsVisible = true
            hideTask?.cancel()
            return
        } else {
            recovery.suspend()
            if duration > 0 && currentTime >= duration - 0.15 { seek(to: 0) }
            transport.play()
        }
        scheduleHide()
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() } else { hideTask?.cancel() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard panel == nil, !seeking, playing else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { controlsVisible = false }
        }
    }

    @MainActor private func start() async {
        guard UsageWindow.isActive() else { dismiss(); return }
        let source: URL
        if let download {
            guard let url = download.file, url.isFileURL else {
                OfflineLibrary.shared.fileError = "本机文件已失效，未切换到在线播放。"
                dismiss()
                return
            }
            source = url
        } else {
            source = OfflineLibrary.shared.file(for: video, episode) ?? episode.url
        }
        // An already enabled device can start its file while verifying with
        // the server. Never grant a new or disabled installation local access.
        let enabled = (UserDefaults.standard.object(forKey: "management_disabled") as? Bool) == false
        if !source.isFileURL || !enabled {
            guard await DeviceManagement.shared.canUse() else { dismiss(); return }
        }
        guard !Task.isCancelled else { return }
        lastManagementPoll = Date()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let offset = LocalLibrary.shared.offset(video, episode)
        localURL = source.isFileURL ? source : nil
        currentTime = offset
        transport.open(source, at: offset)
        if download != nil || (queue.episodes.isEmpty && source.isFileURL) {
            // The downloads screen and offline history never fetch a playlist.
            let local = OfflineLibrary.shared.items.reversed().compactMap { row -> Episode? in
                guard row.video.id == video.id, row.file?.isFileURL == true else { return nil }
                return row.episode
            }
            queue = EpisodeQueue(episode, in: local, localOnly: true)
        }
        controlsVisible = true
        scheduleHide()
        if !rotateInPlace && orientationTask == nil { requestOrientation(.landscape) }
        // History holds a single episode. Begin playback before reloading
        // its episode list, and discard results if a source switch won the race.
        let active = await DeviceManagement.shared.canUse(force: true)
        guard !Task.isCancelled else { return }
        if !active {
            transport.pause()
            dismiss()
            return
        }
        let original = video
        if queue.episodes.isEmpty && !queue.localOnly {
            let entries = (try? await VideoAPI.episodes(for: original)) ?? []
            guard !Task.isCancelled, video.id == original.id, queue.episodes.isEmpty else { return }
            queue = EpisodeQueue(episode, in: entries)
            playNextIfReady()
        }
    }

    private func rememberPosition() {
        guard didPlay, !seeking, pendingTarget == nil, !showLocalHelp, !transport.failed,
              let seconds = player?.currentTime().seconds, seconds.isFinite, seconds >= 0 else { return }
        lastSaved = Date()
        LocalLibrary.shared.save(video, episode, seconds, duration)
    }

    private func stop() {
        pendingAutoplay = nil
        switchTask?.cancel()
        rememberPosition()
        hideTask?.cancel()
        hintTask?.cancel()
        orientationTask?.cancel()
        orientationTask = nil
        transport.close()
        requestOrientation(.portrait)
    }

    private func tick() {
        if Date().timeIntervalSince(lastManagementPoll) >= 600 {
            lastManagementPoll = Date()
            Task {
                if !(await DeviceManagement.shared.canUse(force: true)) {
                    stop()
                    dismiss()
                }
            }
        }
        guard UsageWindow.isActive() else {
            transport.close()
            dismiss()
            return
        }
        guard let player, !transport.switching else { return }
        let seconds = player.currentTime().seconds
        if !seeking, pendingTarget == nil, seconds.isFinite, !transport.failed { currentTime = seconds }
        let length = player.currentItem?.duration.seconds ?? 0
        if length.isFinite && length > 0 && length != duration { duration = length }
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
            UserDefaults.standard.set("\(pixels)P", forKey: "quality_" + video.id)
        }
    }

    private func toggleOrientation(landscape: Bool) {
        guard orientationTask == nil else { return }
        if rotateInPlace {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) { rotateInPlace = false }
            return
        }

        // UIKit animates the window around its centre. Do not also transform
        // the video while that rotation is starting. A bounds change cancels
        // the fallback, so it only runs if the window stayed locked.
        orientationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            orientationTask = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) { rotateInPlace = true }
        }
        requestOrientation(landscape ? .portrait : .landscape)
    }

    private func requestOrientation(_ orientation: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive && $0.windows.contains(where: { $0.isKeyWindow }) }) else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in
            // When the system declines, the player can still rotate inside the current window.
        }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let value = Int(seconds)
        if value >= 3600 {
            return String(format: "%02d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}

private struct BufferedTimeline: View {
    @Binding var value: Double
    let buffered: Double
    let onEditingChanged: (Bool) -> Void

    @State private var grabOffset: CGFloat?
    @GestureState private var touching = false
    private let trackHeight: CGFloat = 5
    private var diameter: CGFloat { trackHeight * 1.5 }
    private var radius: CGFloat { diameter / 2 }

    init(value: Binding<Double>, buffered: Double, onEditingChanged: @escaping (Bool) -> Void) {
        _value = value
        self.buffered = buffered
        self.onEditingChanged = onEditingChanged
    }

    private func fraction(_ number: Double) -> Double {
        number.isFinite ? min(1, max(0, number)) : 0
    }

    var body: some View {
        GeometryReader { bounds in
            let length = max(1, bounds.size.width - 2 * radius)
            let played = length * CGFloat(fraction(value))
            let loaded = length * CGFloat(fraction(buffered))
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Color(white: 0.29)
                    Color(white: 0.62).frame(width: loaded)
                    Color.white.frame(width: played)
                }
                .frame(width: length, height: trackHeight)
                .clipShape(Capsule())
                .padding(.horizontal, radius)
                Circle().fill(.white)
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: played)
            }
            .frame(width: bounds.size.width, height: bounds.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($touching) { _, active, _ in active = true }
                .onChanged { drag in
                    if grabOffset == nil {
                        let delta = drag.startLocation.x - (radius + played)
                        grabOffset = abs(delta) <= 10 ? delta : 0
                        onEditingChanged(true)
                    }
                    value = fraction(Double((drag.location.x - radius - (grabOffset ?? 0)) / length))
                }
                .onEnded { _ in finishEditing() })
        }
        .frame(height: 44)
        // A cancelled gesture can reset GestureState without invoking onEnded.
        .onChange(of: touching) { active in
            if !active { finishEditing() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue(Text(fraction(value), format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            guard grabOffset == nil else { return }
            let target: Double
            switch direction {
            case .increment: target = fraction(value + 0.05)
            case .decrement: target = fraction(value - 0.05)
            @unknown default: return
            }
            guard target != value else { return }
            onEditingChanged(true)
            value = target
            onEditingChanged(false)
        }
    }

    private func finishEditing() {
        guard grabOffset != nil else { return }
        grabOffset = nil
        onEditingChanged(false)
    }
}

private enum EpisodePanelMode {
    case download, favorite
    var title: String { self == .download ? "下载选集" : "收藏选集" }
    var action: String { self == .download ? "下载" : "收藏" }
}

private struct PlayerEpisodePanel: View {
    let mode: EpisodePanelMode
    let video: Video
    let queue: EpisodeQueue
    let safe: EdgeInsets
    let close: (String?) -> Void

    @EnvironmentObject private var store: VideoStore
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var selected = Set<String>()
    @State private var online: [Episode] = []
    @State private var loading = false
    @State private var submitting = false
    @State private var folderID: UUID?
    @State private var creating = false
    @State private var newName = ""
    @State private var notice: String?

    private var folder: FavoriteFolder? {
        store.folders.first { $0.id == folderID } ?? store.folders.first
    }

    private var accent: Color {
        mode == .download ? Color(red: 0.39, green: 0.9, blue: 0.79) : Color(red: 1, green: 0.82, blue: 0.39)
    }

    private var episodes: [Episode] {
        let list = online.isEmpty ? queue.episodes : online
        var seen = Set<String>()
        return (list.isEmpty ? [queue.current] : list).filter { seen.insert(VideoGroup.bookmarkKey($0)).inserted }
    }

    // Match the library's per-source download identity. Failed tasks are
    // selectable so enqueue can check existing files before retrying.
    private func savedStates() -> [String: String] {
        var states = [String: String]()
        if mode == .favorite {
            for key in folder?.markedEpisodeKeys(for: video) ?? [] { states[key] = "已收藏" }
        } else {
            for item in downloads.items where item.video.id == video.id && item.error == nil {
                states[item.episode.name] = item.status
            }
        }
        return states
    }

    private func itemKey(_ ep: Episode) -> String {
        mode == .download ? ep.name : VideoGroup.bookmarkKey(ep)
    }

    var body: some View {
        let list = episodes
        let states = savedStates()
        let available = list.filter { states[itemKey($0)] == nil }
        let chosen = available.filter { selected.contains(VideoGroup.bookmarkKey($0)) }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(mode.title).font(.headline)
                if loading {
                    ProgressView().tint(.white)
                } else {
                    Text(countText(list.count)).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 0)
                Button { close(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("关闭选集")
            }
            if mode == .favorite { folderPicker }
            grid(list, states: states)
            HStack(spacing: 14) {
                let all = !available.isEmpty && chosen.count == available.count
                Button(all ? "取消全选" : "全选") {
                    selected = all ? [] : Set(available.map(VideoGroup.bookmarkKey))
                }
                .font(.subheadline.weight(.medium))
                .frame(minWidth: 64, minHeight: 44)
                .disabled(available.isEmpty)
                .opacity(available.isEmpty ? 0.4 : 1)
                Button { submit(chosen) } label: {
                    Text(submitting ? "正在加入…" : "\(mode.action)（\(chosen.count)）")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Color.black.opacity(0.9))
                        .background(accent, in: Capsule())
                }
                .disabled(chosen.isEmpty)
                .opacity(chosen.isEmpty ? 0.42 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(submitting)
        .foregroundStyle(.white)
        .padding(.top, max(8, safe.top))
        .padding(.bottom, max(12, safe.bottom))
        .padding(.leading, 18)
        .padding(.trailing, 18 + safe.trailing)
        .background(Color(red: 0.07, green: 0.08, blue: 0.1).opacity(0.96))
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close(nil) }
        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
            if !submitting && drag.translation.width > 65 && drag.translation.width > abs(drag.translation.height) * 1.5 {
                close(nil)
            }
        })
        .alert("新建收藏", isPresented: $creating) {
            TextField("收藏名称", text: $newName)
            Button("创建") { folderID = store.createFolder(newName) }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert(mode.title, isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .task {
            // Only an explicit request for a picker may expand an offline playlist.
            // The playing queue remains local-only even if this request succeeds.
            guard queue.localOnly || queue.episodes.isEmpty else { return }
            loading = true
            defer { loading = false }
            guard await DeviceManagement.shared.canUse(), !Task.isCancelled,
                  let result = try? await VideoAPI.episodes(for: video), !Task.isCancelled,
                  !result.isEmpty, queue.localOnly || queue.episodes.isEmpty else { return }
            online = result
        }
    }

    private func countText(_ count: Int) -> String {
        if online.isEmpty && queue.localOnly { return "本机 \(count) 集" }
        if online.isEmpty && queue.episodes.isEmpty { return "当前剧集" }
        return "共 \(count) 集"
    }

    private var folderPicker: some View {
        Menu {
            ForEach(store.folders) { item in
                Button { folderID = item.id } label: {
                    if item.id == folder?.id { Label(item.name, systemImage: "checkmark") }
                    else { Text(item.name) }
                }
            }
            Button { newName = ""; creating = true } label: { Label("新建收藏", systemImage: "plus") }
        } label: {
            HStack(spacing: 8) {
                Text("收藏至").foregroundStyle(.white.opacity(0.65))
                Text(folder?.name ?? "默认收藏").lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.caption)
            }
            .font(.subheadline)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func grid(_ list: [Episode], states: [String: String]) -> some View {
        let current = VideoGroup.bookmarkKey(queue.current)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 9) {
                    ForEach(list) { ep in
                        let key = VideoGroup.bookmarkKey(ep)
                        cell(ep, current: key == current, status: states[itemKey(ep)])
                            .id(key)
                    }
                }
                .padding(.vertical, 3)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: list.count) { _ in proxy.scrollTo(current, anchor: .center) }
        }
    }

    private func cell(_ ep: Episode, current: Bool, status: String?) -> some View {
        let key = VideoGroup.bookmarkKey(ep)
        let chosen = selected.contains(key) && status == nil
        let name = ep.name.isEmpty ? "正片" : ep.name
        return Button {
            if !selected.insert(key).inserted { selected.remove(key) }
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    if current { Image(systemName: "play.fill").font(.system(size: 9)) }
                    Text(name).font(.subheadline.weight(.medium))
                        .lineLimit(2).minimumScaleFactor(0.75)
                }
                if let status {
                    Text(status).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 3)
            .foregroundStyle(chosen ? .black : (current ? accent : Color.white.opacity(status == nil ? 0.94 : 0.55)))
            .background(chosen ? accent : Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if current && !chosen { RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.6)) }
            }
        }
        .disabled(status != nil)
        .accessibilityLabel((current ? "正在播放，" : "") + name)
        .accessibilityValue(status ?? (chosen ? "已选" : "未选"))
    }

    private func submit(_ chosen: [Episode]) {
        guard !submitting, !chosen.isEmpty else { return }
        if mode == .favorite {
            guard let id = folder?.id ?? store.createFolder("默认收藏"),
                  store.addEpisodes(chosen, of: video, to: id) else { return }
            close("已收藏 \(chosen.count) 集")
            return
        }
        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            var added = 0
            for ep in chosen {
                await downloads.enqueue(video, ep)
                if let item = downloads.item(video, ep), item.error == nil {
                    added += 1
                }
            }
            if added == chosen.count {
                close("已加入下载 \(added) 集")
            } else {
                notice = downloads.fileError ?? "有 \(chosen.count - added) 集未能加入下载，请在下载管理中查看。"
                downloads.fileError = nil
            }
        }
    }
}
