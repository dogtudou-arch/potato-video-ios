import SwiftUI

struct PlayerEpisodePanel: View {
    let mode: EpisodePanelMode
    let video: Video
    let queue: EpisodeQueue
    let safe: EdgeInsets
    let close: (String?) -> Void

    @EnvironmentObject private var favorites: FavoritesStore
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
        let id = folderID ?? favorites.episodeStatus(for: video).preferredFolderID
        return favorites.folders.first { $0.id == id } ?? favorites.folders.first
    }

    private var accent: Color {
        mode == .download ? Color(red: 0.39, green: 0.9, blue: 0.79) : Color(red: 1, green: 0.82, blue: 0.39)
    }

    private var episodes: [Episode] {
        let list = online.isEmpty ? queue.episodes : online
        var seen = Set<String>()
        return (list.isEmpty ? [queue.current] : list).filter { seen.insert(VideoGroup.bookmarkKey($0)).inserted }
    }

    private struct CellStatus {
        let text: String
        let locked: Bool
    }

    private func savedStates(for episodes: [Episode]) -> [String: CellStatus] {
        if mode == .download {
            return downloads.states(for: video).mapValues {
                CellStatus(text: $0.label, locked: !$0.canSelect)
            }
        }
        let saved = favorites.episodeStatus(for: video)
        var states = [String: CellStatus]()
        for episode in episodes {
            if let text = saved.label(for: episode) {
                states[VideoGroup.bookmarkKey(episode)] = CellStatus(text: text, locked: true)
            }
        }
        return states
    }

    var body: some View {
        let list = episodes
        let states = savedStates(for: list)
        let available = list.filter { states[VideoGroup.bookmarkKey($0)]?.locked != true }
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
            Button("创建") { folderID = favorites.createFolder(newName) }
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
            ForEach(favorites.folders) { item in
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

    private func grid(_ list: [Episode], states: [String: CellStatus]) -> some View {
        let current = VideoGroup.bookmarkKey(queue.current)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 9) {
                    ForEach(list) { ep in
                        let key = VideoGroup.bookmarkKey(ep)
                        cell(ep, current: key == current, status: states[key])
                            .id(key)
                    }
                }
                .padding(.vertical, 3)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: list.count) { _ in proxy.scrollTo(current, anchor: .center) }
        }
    }

    private func cell(_ ep: Episode, current: Bool, status: CellStatus?) -> some View {
        let key = VideoGroup.bookmarkKey(ep)
        let locked = status?.locked == true
        let chosen = selected.contains(key) && !locked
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
                    Text(status.text).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(chosen ? Color.black.opacity(0.8) : (locked ? accent : Color.orange))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 3)
            .foregroundStyle(chosen ? .black : (current ? accent : Color.white.opacity(locked ? 0.68 : 0.94)))
            .background(chosen ? accent : Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if current && !chosen { RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.6)) }
            }
        }
        .disabled(locked)
        .accessibilityLabel((current ? "正在播放，" : "") + name)
        .accessibilityValue(chosen ? "已选" : (status?.text ?? "未选"))
    }

    private func submit(_ chosen: [Episode]) {
        guard !submitting, !chosen.isEmpty else { return }
        if mode == .favorite {
            guard let id = folder?.id ?? favorites.createFolder("默认收藏") else { return }
            let count = favorites.addUnmarkedEpisodes(chosen, of: video, to: id)
            close(count == 0 ? "已收藏" : "已收藏 \(count) 集")
            return
        }
        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            let (added, failed) = await downloads.enqueue(video, episodes: chosen)
            if failed == 0 {
                close(added == 0 ? "已下载或已在队列中" : "已加入下载 \(added) 集")
            } else {
                notice = downloads.fileError ?? "有 \(failed) 集未能加入下载，请在下载管理中查看。"
                downloads.fileError = nil
            }
        }
    }
}

// This panel uses only the current playback queue. In particular, opening an
// offline folder never expands it to include the provider's online episodes.
@MainActor struct PlayingEpisodesPanel: View {
    @ObservedObject var session: PlaybackSession
    let safe: EdgeInsets
    let close: () -> Void

    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var entries = [Entry]()
    private let accent = Color(red: 0.39, green: 0.9, blue: 0.79)

    init(session: PlaybackSession, safe: EdgeInsets, close: @escaping () -> Void) {
        self.session = session
        self.safe = safe
        self.close = close
    }

    private struct Entry: Identifiable {
        let id: String
        let episode: Episode
        let current: Bool
        let finished: Bool
        let position: Double
        let fraction: Double?
        let saved: Bool
        let otherSource: Bool
        let number: Int?

        var name: String { episode.name.isEmpty ? "正片" : episode.name }
    }

    // Keep file checks and history matching off the playback clock. Refresh
    // when a history launch fills its queue or an episode finishes downloading.
    private func refresh() {
        let queue = session.queue
        let watched = LocalLibrary.shared.lastWatched(session.video)
        let states: [String: DownloadEpisodeState] = queue.localOnly ? [:] : downloads.states(for: session.video)
        let current = VideoGroup.bookmarkKey(queue.current)
        var seen = Set<String>()
        var rows = [Entry]()
        for episode in queue.episodes + [queue.current] {
            let key = VideoGroup.bookmarkKey(episode)
            guard seen.insert(key).inserted else { continue }
            let local = queue.localOnly || states[key]?.kind == .saved
            let other = local && !queue.localOnly && states[key]?.row.video.id != session.video.id
            let row = Entry(id: key, episode: episode, current: key == current,
                            finished: watched?.finished(episode) == true,
                            position: watched?.position(for: episode) ?? 0,
                            fraction: watched?.fraction(for: episode),
                            saved: local, otherSource: other,
                            number: VideoGroup.downloadEpisodeNumber(episode))
            rows.append(row)
        }
        if rows.allSatisfy({ $0.number != nil }) {
            rows.sort { ($0.number ?? 0) < ($1.number ?? 0) }
        }
        entries = rows
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(session.queue.localOnly ? "本机选集" : "选集").font(.headline)
                Text("共 \(entries.count) 集").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("关闭选集")
            }
            grid
        }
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
        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { drag in
            if drag.translation.width > 65 && drag.translation.width > abs(drag.translation.height) * 1.5 {
                close()
            }
        })
        .onAppear { refresh() }
        .onChange(of: session.queue.episodes) { _ in refresh() }
        .onChange(of: session.episode) { _ in refresh() }
        .onChange(of: downloads.items.compactMap(\.path)) { _ in refresh() }
    }

    private var grid: some View {
        let current = entries.first(where: \.current)?.id
        let columns = [GridItem(.adaptive(minimum: 80), spacing: 8)]
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 9) {
                    ForEach(entries) { row in
                        cell(row).id(row.id)
                    }
                }
                .padding(.vertical, 3)
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            .onChange(of: current) { target in
                if let target { proxy.scrollTo(target, anchor: .center) }
            }
            .onChange(of: entries.count) { _ in
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
    }

    private func cell(_ row: Entry) -> some View {
        let progress: Double? = row.current && session.duration > 0
            ? session.currentTime / session.duration : row.fraction
        let watched = !row.current && row.finished
        let saved = row.saved && !row.otherSource
        let color = row.current ? Color.black : Color.white
        return Button {
            close()
            if !row.current { session.selectEpisode(row.episode) }
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    if row.current { Image(systemName: "play.fill").font(.system(size: 9)) }
                    Text(verbatim: row.name).font(.subheadline.weight(.medium))
                        .lineLimit(2).minimumScaleFactor(0.75)
                    if saved { Image(systemName: "arrow.down.circle.fill").font(.caption) }
                }
                if watched {
                    Label("已看完", systemImage: "checkmark").font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                } else if let progress, progress > 0 {
                    ProgressView(value: min(1, progress)).tint(row.current ? Color.black : accent)
                        .padding(.horizontal, 8)
                } else if !row.current && row.position > 0 {
                    Text(session.time(row.position)).font(.caption2.monospacedDigit())
                }
                if row.otherSource {
                    Text("其他源已下载").font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(4)
            .foregroundStyle(color)
            .background(row.current ? accent : Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(!row.current && (session.transport.switching || session.seeking || session.pendingTarget != nil))
        .accessibilityLabel((row.current ? "当前剧集，" : "播放") + row.name)
        .accessibilityValue(accessibilityStatus(row))
    }

    private func accessibilityStatus(_ row: Entry) -> String {
        var parts = [String]()
        if row.saved { parts.append(row.otherSource ? "其他片源已下载" : "已下载") }
        let seconds = row.current ? session.currentTime : row.position
        if !row.current && row.finished { parts.append("已看完") }
        else if seconds > 0 { parts.append("看到" + session.time(seconds)) }
        return parts.joined(separator: "，")
    }
}
