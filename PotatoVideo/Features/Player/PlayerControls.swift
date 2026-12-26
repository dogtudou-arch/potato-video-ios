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
            Text(session.video.title + " · " + session.episode.name)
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
                .frame(width: 44, height: 44)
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
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.showLocalHelp || session.showStreamHelp ? "重试" : (session.playing ? "暂停" : "播放"))
                if session.queue.previous != nil || session.queue.next != nil {
                    episodeButton(session.queue.next, symbol: "forward.end.fill", label: "下一集")
                }
                playbackTime.padding(.horizontal, 3)
                Spacer(minLength: 0)
                if !session.queue.localOnly && session.localURL == nil && session.player != nil {
                    Button {
                        session.presentSources()
                    } label: {
                        Image(systemName: "square.3.layers.3d")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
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
                        .frame(width: 44, height: 44).contentShape(Rectangle())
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
