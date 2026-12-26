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
        favorites.folders.first { $0.id == folderID } ?? favorites.folders.first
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
            guard let id = folder?.id ?? favorites.createFolder("默认收藏"),
                  favorites.addEpisodes(chosen, of: video, to: id) else { return }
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
