import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor struct PlayerScreen: View {
    @StateObject private var session: PlaybackSession
    @EnvironmentObject private var store: VideoStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotateInPlace = false
    @State private var orientationTask: Task<Void, Never>?
    @State private var gestureKind: GestureKind = .none
    @State private var gestureLevel = 0.0
    @State private var startLevel = 0.0
    private let download: SavedEpisode?
    private let onSwitch: (Video, [Episode], [Video]) -> Void

    private enum GestureKind: Equatable { case none, horizontal, brightness, volume }
    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    init(video: Video, episode: Episode, episodes: [Episode] = [], download: SavedEpisode? = nil,
         alternatives: [Video] = [], onSwitch: @escaping (Video, [Episode], [Video]) -> Void = { _, _, _ in }) {
        _session = StateObject(wrappedValue: PlaybackSession(
            video: video, queue: EpisodeQueue(episode, in: episodes, localOnly: download != nil),
            alternatives: alternatives, services: .live(for: download)))
        self.download = download
        self.onSwitch = onSwitch
    }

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
        .task {
            session.setActive(scenePhase == .active)
            await session.start(download: download?.file) {
                if !rotateInPlace && orientationTask == nil { requestOrientation(.landscape) }
            }
        }
        .alert("切换失败", isPresented: Binding(get: { session.sourceError != nil },
            set: { if !$0 { session.sourceError = nil; session.scheduleHide() } })) {
            Button("好", role: .cancel) {}
        } message: { Text(session.sourceError ?? "") }
        .onChange(of: session.shouldDismiss) { if $0 { dismiss() } }
        .onChange(of: session.video.id) { _ in
            let choice = session.video
            store.rememberSource(choice, in: VideoGroup.containing(choice, in: session.alternatives))
            onSwitch(choice, session.queue.episodes, session.alternatives)
        }
        .onDisappear {
            session.stop()
            orientationTask?.cancel()
            orientationTask = nil
            requestOrientation(.portrait)
        }
        .onChange(of: scenePhase) { session.setActive($0 == .active) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { event in
            guard let code = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: code) else { return }
            switch type {
            case .began:
                let suspended = event.userInfo?[AVAudioSessionInterruptionWasSuspendedKey] as? Bool == true
                let reason = event.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
                session.beginInterruption(wasSuspended: suspended || reason == AVAudioSession.InterruptionReason.appWasSuspended.rawValue)
            case .ended:
                let flags = event.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                session.endInterruption(shouldResume: AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume))
            @unknown default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
            .receive(on: RunLoop.main)) { event in
            if let item = event.object as? AVPlayerItem { session.playbackEnded(item) }
        }
        .onReceive(ticker) { _ in session.tick() }
    }

    private func playbackSurface(_ canvas: PlaybackCanvas) -> some View {
        let stage = canvas.size
        return VideoSurface(player: session.player)
            .frame(width: stage.width, height: stage.height, alignment: .center)
            .clipped()
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(TapGesture(count: 2).onEnded { session.togglePlayback() }
                        .exclusively(before: TapGesture().onEnded { session.presentation.toggle(playing: session.playing) }))
                    .simultaneousGesture(drag(in: stage))
                    .allowsHitTesting(session.presentation.overlay == nil && !session.transport.switching)

                if session.presentation.controlsVisible && session.presentation.overlay == nil {
                    PlayerControls(session: session, landscape: canvas.landscape, rotating: orientationTask != nil) {
                        toggleOrientation(landscape: canvas.landscape)
                    }
                    .padding(canvas.controls)
                }

                if session.showStreamHelp && session.presentation.hint == nil && !session.seeking && !session.transport.switching && !session.presentation.pickingSource {
                    streamHelp.padding(canvas.controls)
                } else if session.showLocalHelp && session.presentation.hint == nil && !session.seeking {
                    localHelp.padding(canvas.controls)
                } else if let seekHint = session.presentation.hint {
                    Text(seekHint)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .background(.black.opacity(0.55), in: Capsule())
                        .allowsHitTesting(false)
                } else if session.showSpinner && !session.seeking && session.localURL == nil && !session.transport.switching && !session.presentation.pickingSource {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(session.reconnecting ? "正在重新连接" : "正在缓冲")
                            .font(.subheadline.monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    .background(.black.opacity(0.6), in: Capsule())
                    .allowsHitTesting(false)
                } else if session.showSpinner && !session.seeking && session.localURL != nil {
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
                    if let panel = session.presentation.overlay, session.presentation.showingSidePanel {
                        let overlayID = session.presentation.overlayID
                        Color.black.opacity(0.24)
                            .contentShape(Rectangle())
                            .onTapGesture { closePanel() }
                            .transition(.opacity)
                        sidePanel(panel, safe: canvas.controls, id: overlayID)
                            .frame(width: min(stage.width * 0.9, 334 + canvas.controls.trailing),
                                   height: stage.height)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                            .zIndex(1)
                    }
                }
                .zIndex(2)
                if session.presentation.pickingSource {
                    sourceOverlay(in: stage).padding(canvas.controls)
                } else if session.transport.switching && session.presentation.showSwitchOverlay {
                    Color.black.opacity(0.4).zIndex(3)
                    VStack(spacing: 16) {
                        ProgressView().tint(.white)
                        Text(session.episodeTarget.map { "正在切换到 " + $0.name } ?? ("正在切换片源 · " + session.time(session.currentTime)))
                        Button("取消") { session.switchTask?.cancel() }.buttonStyle(.bordered)
                    }
                    .foregroundStyle(.white)
                    .zIndex(4)
                }
            }
            .clipped()
            .allowsHitTesting(!session.transport.switching || session.presentation.showSwitchOverlay)
            .rotationEffect(.degrees(canvas.angle), anchor: .center)
            .position(canvas.center)
    }

    @ViewBuilder private func sidePanel(_ panel: PlayerPresentation.Overlay, safe: EdgeInsets, id: UUID) -> some View {
        let dismissPanel = { if session.presentation.overlayID == id { closePanel() } }
        switch panel {
        case .playlist:
            PlayingEpisodesPanel(session: session, safe: safe, close: dismissPanel)
        case .settings:
            PlayerSettingsPanel(session: session, safe: safe, close: dismissPanel)
        case .speed:
            PlaybackSpeedPanel(session: session, safe: safe, close: dismissPanel)
        case .episodes(let mode):
            PlayerEpisodePanel(mode: mode, video: session.video, queue: session.queue, safe: safe) { message in
                if session.presentation.overlayID == id { closePanel(message) }
            }
        case .sources:
            EmptyView()
        }
    }

    private func closePanel(_ message: String? = nil) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
            session.presentation.close(message: message)
        }
        session.scheduleHide()
    }

    private func sourceOverlay(in stage: CGSize) -> some View {
        let dismissPicker = { session.presentation.close(); session.scheduleHide() }
        return ZStack(alignment: .bottom) {
            Color.black.opacity(0.42).onTapGesture(perform: dismissPicker)
            SourceMenu(video: session.video, options: session.alternatives + store.results, discover: true,
                       close: dismissPicker, select: session.switchSource)
                .frame(maxWidth: 520)
                .frame(height: min(stage.height * 0.9, 460))
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .padding(.bottom, 6)
        }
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
                            ? Double(UIScreen.main.brightness) : Double(session.player?.volume ?? 1)
                    }
                }
                if gestureKind == .brightness || gestureKind == .volume {
                    let next = min(1, max(0, startLevel - Double(dy / max(1, size.height))))
                    gestureLevel = next
                    if gestureKind == .brightness {
                        UIScreen.main.brightness = CGFloat(next)
                    } else {
                        session.player?.volume = Float(next)
                    }
                }
            }
            .onEnded { value in
                if gestureKind == .horizontal, abs(value.translation.width) >= 40 {
                    session.seekBy(value.translation.width > 0 ? 15 : -15)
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

    private var streamHelp: some View {
        VStack(spacing: 12) {
            Text("播放暂时中断，进度已保留").font(.subheadline)
            HStack(spacing: 20) {
                Button("原位重试") { session.retryStream(manual: true) }
                Button("切换片源") {
                    session.presentSources()
                }
                .disabled(session.pendingTarget != nil)
            }
            .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }

    private var localHelp: some View {
        VStack(spacing: 12) {
            Text(session.transport.failed ? "本地视频读取失败" : "本地视频仍在加载")
                .font(.headline)
            if let error = (session.player?.currentItem?.error ?? session.player?.error) as NSError? {
                Text("\(error.domain) \(error.code)").font(.caption)
            }
            HStack {
                Button("从头播放") { session.retryLocal(at: 0) }
                Button("从这里重试") { session.retryLocal(at: session.currentTime) }
                Button("跳过 15 秒") { session.retryLocal(at: session.currentTime + 15) }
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

}
