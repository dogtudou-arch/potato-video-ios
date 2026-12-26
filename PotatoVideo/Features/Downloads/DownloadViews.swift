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
    private enum Page: Hashable { case transfers, completed }
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var page: Page = .transfers
    @State private var opened = false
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

    private var visibleItems: [SavedEpisode] {
        if page == .completed { return downloads.items.filter { $0.path != nil } }
        let unfinished = downloads.items.filter { $0.path == nil }
        let running = unfinished.filter { $0.pending && !$0.queued }
        let waiting = unfinished.filter(\.queued).sorted { ($0.queuePosition ?? 0) < ($1.queuePosition ?? 0) }
        return running + waiting + unfinished.filter { !$0.pending }
    }

    private var visibleIDs: Set<String> { Set(visibleItems.map(\.id)) }

    var body: some View {
        downloadList
            .alert("移除这项下载？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
                Button("移除", role: .destructive) {
                    if visibleIDs.contains(item.id) { downloads.remove(item) }
                }
                Button("返回", role: .cancel) {}
            } message: { item in Text(item.video.title + " · " + item.episode.name + ((item.copies ?? []).isEmpty ? "" : "（含全部副本）")) }
            .alert("删除已选下载？", isPresented: Binding(
                get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { ids in
                Button("删除 \(ids.count) 项", role: .destructive) {
                    // A transfer may finish while the confirmation is on screen.
                    selected = downloads.remove(ids: ids.intersection(visibleIDs))
                    selecting = !selected.isEmpty
                }
                Button("取消", role: .cancel) {}
            } message: { ids in
                if page == .transfers {
                    Text("将取消并删除选中的 \(ids.count) 项。已移至「已下载」的内容会保留。")
                } else {
                    Text("将删除选中的 \(ids.count) 项及其本机副本。")
                }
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
        VStack(spacing: 0) {
            pagePicker
            rows.id(page)
        }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("下载管理").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar).tint(MailStyle.green)
            .toolbar { selectionToolbar }
            .onChange(of: visibleIDs) { ids in
                selected.formIntersection(ids)
                if ids.isEmpty { selecting = false }
            }
            .onAppear {
                downloads.restoreExisting()
                if !opened {
                    opened = true
                    if !downloads.items.isEmpty && downloads.items.allSatisfy({ $0.path != nil }) {
                        page = .completed
                    }
                }
            }
            .task {
                while !Task.isCancelled {
                    if page == .transfers { now = Date() }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
    }

    private var pagePicker: some View {
        let saved = downloads.items.filter { $0.path != nil }.count
        let selection = Binding<Page>(get: { page }, set: { destination in
            guard page != destination else { return }
            selected.removeAll()
            selecting = false
            now = Date()
            page = destination
        })
        return Picker("下载状态", selection: selection) {
            Text("正在下载 (\(downloads.items.count - saved))").tag(Page.transfers)
            Text("已下载 (\(saved))").tag(Page.completed)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20).padding(.top, 8)
        .disabled(retrying)
    }

    private var rows: some View {
        let items = visibleItems
        return List {
            if items.isEmpty {
                Text(page == .transfers ? "暂无下载任务，可在影片详情页点击「下载选集」" : "下载完成后，可在这里离线观看。")
                    .foregroundStyle(.secondary)
            }
            ForEach(items) { item in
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
    }

    @ToolbarContentBuilder private var selectionToolbar: some ToolbarContent {
        let ids = visibleIDs
        let allSelected = !ids.isEmpty && selected.isSuperset(of: ids)
        let inPage = selected.intersection(ids)
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if selecting {
                Button(allSelected ? "取消全选" : "全选") {
                    selected = allSelected ? [] : ids
                }
                .disabled(ids.isEmpty || retrying)
            }
            Button(selecting ? "取消" : "选择") {
                selected.removeAll()
                selecting.toggle()
            }
            .disabled(ids.isEmpty || retrying)
        }
        if selecting {
            ToolbarItemGroup(placement: .bottomBar) {
                if page == .transfers { retryButton(inPage) }
                Spacer()
                Button("删除（\(inPage.count)）", role: .destructive) {
                    pendingRemoval = inPage
                }
                .disabled(inPage.isEmpty || retrying)
                .tint(.red)
            }
        }
    }

    private func retryButton(_ ids: Set<String>) -> some View {
        let retryIDs = Set(downloads.retryCandidates(ids: ids).map(\.id))
        return Button(retrying ? "正在重试…" : "批量重试（\(retryIDs.count)）") {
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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.episode.name + " · " + item.status(at: now))
                    .font(.subheadline).foregroundStyle(.secondary)
                if item.pending && !item.queued, let speed = downloads.speedLabel(for: item, at: now) {
                    Spacer(minLength: 0)
                    Text(speed).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(MailStyle.green).lineLimit(1).layoutPriority(1)
                        .accessibilityLabel("下载速度 \(speed)")
                }
            }
            if item.pending {
                transferBar(item)
                if let detail = item.detail(at: now) {
                    Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func transferBar(_ item: SavedEpisode) -> some View {
        if item.progress > 0 {
            ProgressView(value: item.progress)
                .tint(item.queued ? Color.secondary : MailStyle.green)
                .animation(.linear(duration: 0.3), value: item.progress)
        } else if !item.queued && item.receivedData == true && item.secondsWithoutData(at: now) < 15 {
            ReceivingBar()
        } else if !item.queued {
            ProgressView(value: 0.0)
        }
    }

    @ViewBuilder private func actions(_ item: SavedEpisode) -> some View {
        HStack {
            if item.file != nil {
                Button("播放") { playing = item }
            } else if item.queued {
                Button("优先下载") { downloads.prioritize(item) }
            } else if item.isStalled(at: now) {
                Button(reconnecting.contains(item.id) ? "正在连接…" : "重新连接") { stalled = item }
                    .disabled(reconnecting.contains(item.id))
            } else if !item.pending {
                Button(item.verifyOnly == true ? "检查本机" : "下载失败，重试") {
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
            Button(item.pending ? "取消下载" : "删除", role: .destructive) {
                deleting = item
            }
        }.buttonStyle(.borderless)
        if let copies = item.copies, !copies.isEmpty, item.file != nil {
            Button("清理重复副本（\(copies.count)）") { cleanup = item }.buttonStyle(.borderless)
                .font(.subheadline)
        }
    }
}

// Show movement without inventing a percentage when the transfer has no total.
private struct ReceivingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let segment = width * 0.3
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tick in
                let seconds = tick.date.timeIntervalSinceReferenceDate
                let fraction = CGFloat(seconds.truncatingRemainder(dividingBy: 1.6) / 1.6)
                Capsule().fill(MailStyle.green)
                    .frame(width: segment)
                    .offset(x: reduceMotion ? (width - segment) / 2 : (width + segment) * fraction - segment)
            }
        }
        .frame(height: 4)
        .background(Color.secondary.opacity(0.16))
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在接收数据，总大小未知")
    }
}
