import AVFoundation
import SwiftUI

@MainActor struct PlayerControls: View {
    @ObservedObject var session: PlaybackSession
    let landscape: Bool
    let rotating: Bool
    let rotate: () -> Void
    @EnvironmentObject private var favorites: FavoritesStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            topCurtain
            Spacer(minLength: 0)
            bottomCurtain
        }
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
            titleButton
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                panelButton(.download, symbol: "arrow.down.to.line")
                panelButton(.favorite, symbol: currentIsSaved ? "star.fill" : "star")
                Button { show(.settings) } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放设置")
            }
            .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func show(_ target: PlayerPresentation.Overlay) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.26)) {
            session.presentation.present(target)
        }
    }

    private var titleButton: some View {
        let name = session.episode.name
        let canSelect = session.queue.episodes.count > 1
        return Button { show(.playlist) } label: {
            HStack(spacing: 5) {
                Text(session.video.title + (name.isEmpty ? "" : " · " + name))
                    .font(.system(size: 16, weight: .medium)).lineLimit(1)
                    .truncationMode(.middle)
                if canSelect {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
            }
            .frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSelect || session.transport.switching)
        .accessibilityHint(canSelect ? "选集" : "")
    }

    private var controlWidth: CGFloat { landscape ? 44 : 36 }

    private var speedButton: some View {
        let label = String(format: "%g×", Double(session.playbackSpeed))
        return Button { show(.speed) } label: {
            Text(verbatim: label)
                .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: landscape ? 58 : 47, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放倍速")
        .accessibilityValue(label)
    }

    private var currentIsSaved: Bool {
        favorites.episodeStatus(for: session.video).label(for: session.episode) != nil
    }

    private func panelButton(_ mode: EpisodePanelMode, symbol: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.32)) {
                session.presentation.present(.episodes(mode))
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(symbol == "star.fill" ? Color.yellow : Color.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(session.seeking || session.transport.switching || session.player == nil)
        .accessibilityLabel(mode.title)
    }

    private func episodeButton(_ target: Episode?, symbol: String, label: String) -> some View {
        let enabled = target != nil && session.player != nil && !session.seeking && session.pendingTarget == nil && session.switchTask == nil
        return Button {
            if let target { session.selectEpisode(target) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: controlWidth, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.32)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(target?.name ?? "")
    }

    @ViewBuilder private var playbackTime: some View {
        let elapsed = session.time(session.currentTime)
        let total = session.time(session.duration)
        let time = Text(verbatim: "\(elapsed) / \(total)")
            .font(.system(size: 13).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.7)
        if let caption = session.bufferCaption {
            let buffer = Text(verbatim: caption)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.62))
                .lineLimit(1)
                .frame(minWidth: 60, alignment: .leading)
            // Keep the time and buffer inline whenever possible. On a narrow
            // portrait screen, both lines still fit inside the 44pt control row.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) { time; buffer }
                HStack(spacing: 4) {
                    Text(verbatim: "\(elapsed)/\(total)")
                        .font(.system(size: 12).monospacedDigit())
                    buffer
                }
                VStack(spacing: 1) { time; buffer }
            }
        } else {
            time
        }
    }

    private var bottomCurtain: some View {
        VStack(spacing: 0) {
            BufferedTimeline(value: Binding(
                get: { session.duration > 0 ? session.currentTime / session.duration : 0 },
                set: { session.currentTime = $0 * session.duration }
            ), buffered: session.duration > 0 && session.localURL == nil ? session.bufferedUntil / session.duration : 0,
               onEditingChanged: session.setScrubbing)
            .disabled(session.duration <= 0 || session.transport.switching)

            HStack(spacing: 0) {
                if session.queue.previous != nil || session.queue.next != nil {
                    episodeButton(session.queue.previous, symbol: "backward.end.fill", label: "上一集")
                }
                Button(action: session.togglePlayback) {
                    Image(systemName: session.showLocalHelp || session.showStreamHelp ? "arrow.clockwise" : (session.playing ? "pause.fill" : "play.fill"))
                        .font(.system(size: 20))
                        .frame(width: controlWidth, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.showLocalHelp || session.showStreamHelp ? "重试" : (session.playing ? "暂停" : "播放"))
                if session.queue.previous != nil || session.queue.next != nil {
                    episodeButton(session.queue.next, symbol: "forward.end.fill", label: "下一集")
                }
                playbackTime.padding(.horizontal, 3)
                Spacer(minLength: 0)
                speedButton
                if !session.queue.localOnly && session.localURL == nil && session.player != nil {
                    Button {
                        session.presentSources()
                    } label: {
                        Image(systemName: "square.3.layers.3d")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: controlWidth, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.seeking || session.pendingTarget != nil)
                    .accessibilityLabel("切换片源")
                    .accessibilityValue(session.video.source.name)
                }
                Button {
                    rotate()
                    session.scheduleHide()
                } label: {
                    OrientationIcon(collapse: landscape)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                        .frame(width: 20, height: 20)
                        .frame(width: controlWidth, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(rotating)
                .accessibilityLabel(landscape ? "切换到竖屏" : "切换到横屏")
            }
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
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

private let playbackAccent = Color(red: 0.39, green: 0.9, blue: 0.79)

private struct PlaybackPanelStyle: ViewModifier {
    let title: String
    let safe: EdgeInsets
    let close: () -> Void

    func body(content: Content) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("关闭" + title)
            }
            content
        }
        .tint(playbackAccent)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.top, max(8, safe.top))
        .padding(.bottom, max(12, safe.bottom))
        .padding(.leading, 18)
        .padding(.trailing, 18 + safe.trailing)
        .background(Color(red: 0.07, green: 0.08, blue: 0.1).opacity(0.96))
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }
}

private struct PlaybackChoice: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark").font(.caption.bold()) }
                Text(title).font(.subheadline.weight(.medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.76)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(selected ? Color.black : Color.white)
            .background(selected ? playbackAccent : Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor struct PlaybackSpeedPanel: View {
    @ObservedObject var session: PlaybackSession
    let safe: EdgeInsets
    let close: () -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 9) {
                ForEach(2...12, id: \.self) { quarter in
                    let speed = Float(quarter) / 4
                    let label = String(format: "%.3g", Double(speed))
                    PlaybackChoice(title: label + "×", selected: session.playbackSpeed == speed) {
                        session.setSpeed(speed)
                        close()
                    }
                    .accessibilityLabel(label + " 倍速")
                }
            }
        }
        .modifier(PlaybackPanelStyle(title: "播放速度", safe: safe, close: close))
    }
}

@MainActor struct PlayerSettingsPanel: View {
    @ObservedObject var session: PlaybackSession
    let safe: EdgeInsets
    let close: () -> Void
    private enum Section: Hashable { case skip, timer }
    @State private var expanded: Section?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    skipSection.id(Section.skip)
                    Divider().overlay(Color.white.opacity(0.14))
                    Toggle(isOn: $session.autoplayEnabled) {
                        label("自动连播", icon: "play.circle")
                    }
                    .frame(minHeight: 60)
                    Divider().overlay(Color.white.opacity(0.14))
                    timerSection.id(Section.timer)
                }
            }
            .onChange(of: expanded) { value in
                guard let value else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(value, anchor: value == .skip ? .top : .bottom)
                }
            }
        }
        .modifier(PlaybackPanelStyle(title: "播放设置", safe: safe, close: close))
    }

    private func label(_ title: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 21).foregroundStyle(playbackAccent)
            Text(title).font(.body.weight(.medium))
        }
    }

    private func disclosure(_ section: Section, title: String, icon: String, detail: Text) -> some View {
        Button {
            expanded = expanded == section ? nil : section
        } label: {
            HStack(spacing: 8) {
                label(title, icon: icon)
                Spacer(minLength: 0)
                detail.font(.subheadline).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.trailing)
                Image(systemName: expanded == section ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .accessibilityHint(expanded == section ? "轻点收起" : "轻点展开")
    }

    private var skipSection: some View {
        let enabled = session.introSeconds > 0 || session.outroSeconds > 0
        return VStack(spacing: 0) {
            disclosure(.skip, title: "跳过片头片尾", icon: "forward.end", detail: Text(enabled ? "已开启" : "关闭"))
            if expanded == .skip {
                HStack {
                    Text("本剧单独记忆，0 秒不跳过").foregroundStyle(.white.opacity(0.65))
                    Spacer()
                    Button("关闭跳过") { session.setSkip(intro: 0, outro: 0) }
                        .foregroundStyle(playbackAccent).frame(minHeight: 44)
                        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
                }
                .font(.footnote)
                SkipDurationControl(title: "片头", seconds: session.introSeconds) {
                    session.setSkip(intro: $0, outro: session.outroSeconds)
                }
                SkipDurationControl(title: "片尾", seconds: session.outroSeconds) {
                    session.setSkip(intro: session.introSeconds, outro: $0)
                }
                .padding(.bottom, 8)
            }
        }
    }

    private var timerDetail: Text {
        if session.sleepMinutes == -1 { return Text("本集结束") }
        if let end = session.sleepDeadline { return Text(end, style: .timer) }
        return Text("关闭")
    }

    private var timerSection: some View {
        VStack(spacing: 0) {
            disclosure(.timer, title: "定时关闭", icon: "moon", detail: timerDetail)
            if expanded == .timer {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach([0, -1, 15, 30, 45, 60, 90], id: \.self) { minutes in
                        let text = minutes == 0 ? "关闭" : (minutes == -1 ? "本集结束" : "\(minutes) 分钟")
                        PlaybackChoice(title: text, selected: session.sleepMinutes == minutes) {
                            session.setSleep(minutes: minutes)
                            expanded = nil
                        }
                    }
                }
                Text("到时暂停播放").font(.footnote).foregroundStyle(.white.opacity(0.65))
                    .padding(.top, 10)
            }
        }
    }
}

private struct SkipDurationControl: View {
    let title: String
    let seconds: Int
    let apply: (Int) -> Void
    @State private var draft: Double?

    var body: some View {
        let value = Int(draft ?? Double(seconds))
        return VStack(spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(value == 0 ? "关闭" : "\(value) 秒").monospacedDigit().foregroundStyle(playbackAccent)
            }
            .font(.subheadline)
            HStack(spacing: 4) {
                adjust(-1)
                // Preview locally while dragging. Applying every step can trigger
                // playback jumps before the viewer settles on the desired time.
                Slider(value: Binding(get: { draft ?? Double(seconds) }, set: { draft = $0 }),
                       in: 0...300, step: 1, onEditingChanged: { editing in
                    if !editing, let draft {
                        self.draft = nil
                        apply(Int(draft))
                    }
                })
                .accessibilityLabel(title + "跳过时长")
                .accessibilityValue("\(value) 秒")
                adjust(1)
            }
        }
    }

    private func adjust(_ step: Int) -> some View {
        Button { apply(seconds + step) } label: {
            Image(systemName: step < 0 ? "minus" : "plus")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!(0...300).contains(seconds + step) || draft != nil)
        .accessibilityLabel(title + (step < 0 ? "减少一秒" : "增加一秒"))
    }
}
