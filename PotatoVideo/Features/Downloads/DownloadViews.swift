import SwiftUI

struct DownloadPicker: View {
    let video: Video
    let episodes: [Episode]
    @ObservedObject private var downloads = OfflineLibrary.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            let states = downloads.states(for: video)
            List(episodes) { ep in
                let state = states[VideoGroup.bookmarkKey(ep)]
                Button { Task { await downloads.enqueue(video, ep) } } label: {
                    HStack {
                        Text(ep.name).foregroundStyle(.primary)
                        Spacer()
                        Text(state?.label ?? "下载").font(.subheadline)
                    }
                }
                .disabled(state?.canSelect == false)
            }
            .navigationTitle("下载选集").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }.tint(MailStyle.green)
    }
}

struct DownloadList: View {
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var playing: SavedEpisode?
    @State private var deleting: SavedEpisode?
    @State private var cleanup: SavedEpisode?
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var pendingRemoval: Set<String>?
    @State private var retrying = false
    @State private var stalled: SavedEpisode?
    @State private var reconnecting = Set<String>()
    @State private var now = Date()

    var body: some View {
        downloadList
            .alert("移除这项下载？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
                Button("移除", role: .destructive) { downloads.remove(item) }
                Button("返回", role: .cancel) {}
            } message: { item in Text(item.video.title + " · " + item.episode.name + ((item.copies ?? []).isEmpty ? "" : "（含全部副本）")) }
            .alert("删除已选下载？", isPresented: Binding(
                get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { ids in
                Button("删除 \(ids.count) 项", role: .destructive) {
                    selected = downloads.remove(ids: ids)
                    selecting = !selected.isEmpty
                }
                Button("取消", role: .cancel) {}
            } message: { ids in
                Text("已选 \(ids.count) 项。正在下载的任务将取消，本机文件和重复副本将一并删除。")
            }
            .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode, download: row) }
    }

    private var downloadList: some View {
        managedRows
            .alert("重新连接这集？", isPresented: Binding(
                get: { stalled != nil }, set: { if !$0 { stalled = nil } }
            ), presenting: stalled) { item in
                Button("重新连接") {
                    reconnecting.insert(item.id)
                    Task { @MainActor in
                        await downloads.reconnect(item)
                        reconnecting.remove(item.id)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("将重新获取本集的下载地址，未完成的部分可能要重新下载。如果原任务已恢复，就继续原任务。")
            }
            .alert("清理重复副本？", isPresented: Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } }), presenting: cleanup) { item in
                Button("仅清理重复副本", role: .destructive) { downloads.removeCopies(item) }
                Button("取消", role: .cancel) { }
            } message: { _ in Text("保留当前播放用的主文件，只移除同一集的重复文件。建议先确认可以离线播放。") }
            .alert("下载管理", isPresented: Binding(get: { downloads.fileError != nil }, set: { if !$0 { downloads.fileError = nil } })) {
                Button("好") { downloads.fileError = nil }
            } message: { Text(downloads.fileError ?? "") }
    }

    private var managedRows: some View {
        let ids = downloads.items.map(\.id)
        return rows
            .toolbar { selectionToolbar }
            .onChange(of: ids) { ids in
                selected.formIntersection(ids)
                if ids.isEmpty { selecting = false }
            }
            .onAppear { downloads.restoreExisting() }
            .task {
                while !Task.isCancelled {
                    if downloads.items.contains(where: { $0.error == nil && $0.path == nil }) {
                        downloads.refreshProgress()
                        now = Date()
                    }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
    }

    private var rows: some View {
        List {
            if downloads.items.isEmpty {
                Text("暂无下载，可在影片详情页点击「下载选集」").foregroundStyle(.secondary)
            }
            ForEach(downloads.items) { item in
                if selecting {
                    selectionRow(item)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        summary(item)
                        actions(item)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .disabled(retrying)
        .navigationTitle("下载管理").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).tint(MailStyle.green)
    }

    @ToolbarContentBuilder private var selectionToolbar: some ToolbarContent {
        let ids = downloads.items.map(\.id)
        let allSelected = !ids.isEmpty && selected.isSuperset(of: ids)
        let retryIDs = Set(downloads.retryCandidates(ids: selected).map(\.id))
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if selecting {
                Button(allSelected ? "取消全选" : "全选") {
                    selected = allSelected ? [] : Set(ids)
                }
                .disabled(ids.isEmpty || retrying)
            }
            Button(selecting ? "取消" : "选择") {
                selected.removeAll()
                selecting.toggle()
            }
            .disabled(downloads.items.isEmpty || retrying)
        }
        if selecting {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(retrying ? "正在重试…" : "批量重试（\(retryIDs.count)）") {
                    retrying = true
                    Task { @MainActor in
                        defer { retrying = false }
                        if await downloads.retry(ids: retryIDs) {
                            selected.removeAll()
                            selecting = false
                        }
                    }
                }
                .disabled(retrying || retryIDs.isEmpty)
                Spacer()
                Button("删除（\(selected.count)）", role: .destructive) {
                    pendingRemoval = selected
                }
                .disabled(selected.isEmpty || retrying)
                .tint(.red)
            }
        }
    }

    private func selectionRow(_ item: SavedEpisode) -> some View {
        let checked = selected.contains(item.id)
        return Button {
            if !selected.insert(item.id).inserted { selected.remove(item.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(checked ? MailStyle.green : Color.secondary)
                    .accessibilityHidden(true)
                summary(item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func summary(_ item: SavedEpisode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.video.title).font(.headline)
            Text(item.episode.name + " · " + item.status(at: now)).font(.subheadline).foregroundStyle(.secondary)
            if item.error == nil && item.path == nil {
                if item.progress == 0 && item.receivedData == true {
                    ProgressView().controlSize(.small)
                } else {
                    ProgressView(value: item.progress)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ item: SavedEpisode) -> some View {
        HStack {
            if item.file != nil {
                Button("播放") { playing = item }
            } else if item.isStalled(at: now) {
                Button(reconnecting.contains(item.id) ? "正在连接…" : "重新连接") { stalled = item }
                    .disabled(reconnecting.contains(item.id))
            } else if item.error != nil || item.path != nil {
                Button(item.verifyOnly == true ? "检查本机" : "重试") {
                    Task {
                        if item.needsNewAddress {
                            _ = await downloads.retry(ids: [item.id])
                        } else {
                            await downloads.enqueue(item.video, item.episode)
                        }
                    }
                }
            }
            Spacer()
            Button(item.error == nil && item.path == nil ? "取消下载" : "删除", role: .destructive) {
                deleting = item
            }
        }.buttonStyle(.borderless)
        if let copies = item.copies, !copies.isEmpty, item.file != nil {
            Button("清理重复副本（\(copies.count)）") { cleanup = item }.buttonStyle(.borderless)
                .font(.subheadline)
        }
    }
}
