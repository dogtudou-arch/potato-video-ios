import SwiftUI

private enum Theme {
    static let ink = Color(red: 25 / 255, green: 52 / 255, blue: 59 / 255)
    static let muted = Color(red: 76 / 255, green: 104 / 255, blue: 113 / 255)
    static let coral = Color(red: 1, green: 110 / 255, blue: 88 / 255)
    static let teal = Color(red: 35 / 255, green: 169 / 255, blue: 154 / 255)
}

struct FrostedBackground: View {
    var body: some View {
        GeometryReader { geometry in
            Image("Background")
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .blur(radius: 22)
                .overlay(Color.white.opacity(0.47))
                .clipped()
        }
        .ignoresSafeArea()
    }
}

struct HomeView: View {
    @EnvironmentObject private var store: VideoStore
    @State private var inboxOpen = false
    @State private var editingHistory = false
    @State private var confirmingDelete = false
    @FocusState private var searchFocused: Bool

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            ZStack {
                FrostedBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 4) {
                            InboxButton { searchFocused = false; inboxOpen = true }
                            Spacer(minLength: 0)
                            HStack(spacing: 8) {
                                Image("Dog").resizable().scaledToFit()
                                    .frame(width: 43, height: 45).frame(width: 52, height: 52)
                                    .background(.white.opacity(0.7)).clipShape(Circle())
                                Text("土豆视频").font(.system(size: 27, weight: .bold))
                                    .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(Theme.ink)
                            }
                            Spacer(minLength: 0)
                            SettingsLink()
                        }
                        .padding(.top, 16)

                        HStack(spacing: 10) {
                            TextField("你想看什么", text: $store.query)
                                .focused($searchFocused)
                                .submitLabel(.search)
                                .onSubmit(runSearch)
                                .padding(.horizontal, 15)
                                .frame(height: 54)
                                .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                                .onChange(of: store.query) { value in
                                    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.clearSearch()
                                        editingHistory = false
                                    }
                                }
                            Button("搜索", action: runSearch)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 82, height: 54)
                                .background(Theme.coral, in: RoundedRectangle(cornerRadius: 15))
                        }

                        if store.showingResults {
                            resultsSection
                        } else if !store.history.isEmpty {
                            historySection
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 36)
                }
            }
            .disabled(inboxOpen)
            .accessibilityHidden(inboxOpen)
            .overlay {
                if inboxOpen { InboxPanel { inboxOpen = false } }
            }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("删除全部搜索历史？", isPresented: $confirmingDelete) {
                Button("全部删除", role: .destructive) {
                    store.clearHistory()
                    editingHistory = false
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索历史")
                    .font(.system(size: 19, weight: .bold))
                Spacer()
                if editingHistory {
                    Button("全部删除") { confirmingDelete = true }
                        .foregroundStyle(Theme.muted)
                    Button("完成") { editingHistory = false }
                } else {
                    Button { editingHistory = true } label: {
                        Image(systemName: "trash")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("编辑搜索历史")
                }
            }
            .foregroundStyle(Theme.ink)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(store.history, id: \.self) { item in
                    HStack {
                        Button {
                            if !editingHistory {
                                store.query = item
                                runSearch()
                            }
                        } label: {
                            Text(item)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if editingHistory {
                            Button { store.deleteHistory(item) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }
                            .accessibilityLabel("删除" + item)
                        }
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 48)
                }
            }
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索结果")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                if store.isSearching && !store.results.isEmpty {
                    ProgressView().tint(Theme.coral)
                }
            }
            if store.results.isEmpty {
                if store.isSearching {
                    ProgressView()
                        .tint(Theme.coral)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 30)
                } else {
                    Text(store.searchMessage)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
                }
            } else {
                ForEach(store.results.sorted { $0.title < $1.title }) { video in
                    NavigationLink(destination: DetailView(video: video)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(video.title)
                                .font(.system(size: 16, weight: .medium))
                            if !video.details.isEmpty {
                                Text(video.details)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func runSearch() {
        searchFocused = false
        store.search(store.query)
    }
}

private struct SettingsLink: View {
    @AppStorage(InboxEntry.key) private var saved = Data()
    var body: some View {
        let pending = InboxEntry.items(saved).contains { $0.version != nil && !$0.read }
        NavigationLink(destination: SettingsScreen()) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42).background(.white.opacity(0.85), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if pending {
                        Circle().fill(.red).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(4)
                    }
                }.frame(width: 48, height: 48)
        }
        .accessibilityLabel(pending ? "设置，有新版本" : "设置").buttonStyle(.plain)
    }
}

private struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VideoStore
    @AppStorage(InboxEntry.key) private var saved = Data()
    @AppStorage("management_disabled") private var disabled = false
    @State private var updates = false

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let newVersion = InboxEntry.items(saved).compactMap(\.version).first
        let total = Set(store.folders.flatMap { $0.videos.map(\.id) }).count
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left").font(.headline)
                                .frame(width: 42, height: 42).background(.white.opacity(0.8), in: Circle())
                        }.accessibilityLabel("返回首页")
                        Text("设置").font(.title2.bold())
                    }.padding(.bottom, 8)
                    VStack(spacing: 0) {
                        NavigationLink(destination: FavoritesView()) {
                            row("star.fill", "我的收藏", "\(total) 部", .orange, true)
                        }
                        Divider().padding(.leading, 62)
                        Button { updates = true } label: {
                            row("arrow.down.circle.fill", "版本更新", newVersion.map { "新版本 " + $0 } ?? version, MailStyle.green, true)
                        }
                    }.background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 20))
                    Text("常规状态").font(.subheadline.bold()).foregroundStyle(Theme.muted).padding(.top, 10)
                    VStack(spacing: 0) {
                        row("device", "当前平台", UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone", .blue)
                        Divider().padding(.leading, 62)
                        row("checkmark.shield.fill", "使用状态", disabled ? "已停用" : "已启用", disabled ? .red : MailStyle.green)
                        Divider().padding(.leading, 62)
                        row("internaldrive.fill", "收藏存储", "仅本机", Theme.muted)
                    }.background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 20))
                }
                .foregroundStyle(Theme.ink).buttonStyle(.plain).padding(18)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .disabled(updates).accessibilityHidden(updates)
        .overlay { if updates { InboxPanel(updates: true) { updates = false } } }
    }

    private func row(_ icon: String, _ title: String, _ value: String, _ tint: Color, _ linked: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon == "device" ? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone") : icon)
                .foregroundStyle(tint).frame(width: 34, height: 34)
                .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.body.weight(.medium))
            Spacer(minLength: 0)
            Text(value).font(.subheadline).foregroundStyle(Theme.muted)
            if linked { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.muted) }
        }
        .padding(.horizontal, 16).frame(minHeight: 66).contentShape(Rectangle())
    }
}

private struct InboxButton: View {
    @AppStorage(InboxEntry.key) private var saved = Data()
    @AppStorage(DeveloperAPI.unreadKey) private var replies = 0
    let open: () -> Void

    var body: some View {
        let list = InboxEntry.items(saved)
        let pending = list.filter { $0.version == nil && !$0.read }.count
        Button(action: open) {
            Image(systemName: "bell")
                .font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42).background(.white.opacity(0.85), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if pending + replies > 0 {
                        Circle().fill(Color.red).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(4)
                    }
                }.frame(width: 48, height: 48)
        }
        .accessibilityLabel("推送与开发者对话，共 \(pending + replies) 条未读")
        .buttonStyle(.plain)
    }
}

private enum MailStyle {
    static let green = Color(red: 0, green: 0.46, blue: 0.35)
    static let faint = Color(red: 0.91, green: 0.97, blue: 0.94)
    static let mist = Color(red: 0.94, green: 0.96, blue: 0.955)
}

private struct InboxPanel: View {
    var updates = false
    let close: () -> Void
    @AppStorage(InboxEntry.key) private var saved = Data()
    @AppStorage(DeveloperAPI.unreadKey) private var replies = 0
    @State private var chat = UserDefaults.standard.integer(forKey: DeveloperAPI.unreadKey) > 0
    @State private var checking = false
    @State private var status = ""
    @State private var expanded = Set<String>()
    @State private var draft = ""

    var body: some View {
        let entries = InboxEntry.items(saved).filter { ($0.version != nil) == updates }
        GeometryReader { bounds in
            let compact = bounds.size.height < 440
            ZStack {
                Color(red: 0.04, green: 0.11, blue: 0.12).opacity(0.46)
                    .ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true)
                VStack(spacing: compact ? 6 : 15) {
                    HStack {
                        Text(updates ? "版本更新" : "消息中心").font(.system(size: 19, weight: .bold))
                        Spacer()
                        Button(action: close) {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.muted).frame(width: 36, height: 36)
                                .background(MailStyle.mist, in: Circle())
                        }.accessibilityLabel("关闭")
                    }
                    if !updates {
                        HStack(spacing: 2) {
                            segment("推送消息", chatTab: false, unread: entries.filter { !$0.read }.count)
                            segment("与开发者对话", chatTab: true, unread: replies)
                        }
                        .padding(4).background(MailStyle.mist, in: RoundedRectangle(cornerRadius: 13))
                    }
                    if chat && !updates { DeveloperConversation(draft: $draft, compact: compact) }
                    else { feed(entries) }
                }
                .buttonStyle(.plain).tint(MailStyle.green).foregroundStyle(Theme.ink)
                .padding(compact ? 12 : 20)
                .frame(maxWidth: 460)
                .frame(height: min(580, max(180, bounds.size.height - (compact ? 12 : 36))))
                .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 14).environment(\.colorScheme, .light)
                .accessibilityAction(.escape) { close() }
            }.frame(width: bounds.size.width, height: bounds.size.height)
        }
        .task { await refresh() }
    }

    private func segment(_ title: String, chatTab: Bool, unread: Int) -> some View {
        let active = chat == chatTab
        return Button { chat = chatTab } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
                if unread > 0 {
                    if chatTab {
                        Text(unread > 99 ? "99+" : "\(unread)").font(.caption2.bold())
                            .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                    } else { Circle().fill(.red).frame(width: 7, height: 7) }
                }
            }
            .foregroundStyle(active ? MailStyle.green : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(active ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(active ? 0.05 : 0), radius: 3, y: 2)
            .contentShape(Rectangle())
        }
        .accessibilityValue(unread == 0 ? "" : "\(unread) 条未读")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func feed(_ entries: [InboxEntry]) -> some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if updates {
                    HStack {
                        Text("当前版本 · \(platform) \(version)").font(.subheadline)
                        Spacer(minLength: 4)
                        Button(checking ? "检查中…" : "检查新版本") { Task { await refresh() } }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(MailStyle.green)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(MailStyle.faint, in: Capsule()).disabled(checking)
                    }
                }
                if !status.isEmpty {
                    Text(status).font(.subheadline).foregroundStyle(Theme.muted)
                } else if updates && !checking {
                    Text(entries.contains(where: { $0.version != nil }) ? "有新版本可用" : "暂无可用更新")
                        .font(.subheadline).foregroundStyle(MailStyle.green)
                }
                if !updates && entries.isEmpty {
                    Divider()
                    Text("暂无推送消息").foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                ForEach(entries) { item in
                    if item.version == nil { Divider() }
                    notice(item)
                }
                Text(updates ? "更新由你选择安装。" : "搜索记录和收藏只保存在本机。")
                    .font(.caption).foregroundStyle(Theme.muted).padding(.top, 6)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.refreshable { await refresh() }
    }

    private func notice(_ item: InboxEntry) -> some View {
        let isOpen = expanded.contains(item.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if isOpen { expanded.remove(item.id) }
                else { expanded.insert(item.id); InboxEntry.markRead(item.id) }
            } label: {
                HStack {
                    if !item.read { Circle().fill(.red).frame(width: 7, height: 7) }
                    Text(verbatim: item.title).font(.headline).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(Theme.muted)
                }.frame(minHeight: 36).contentShape(Rectangle())
            }
            if isOpen {
                Text(verbatim: item.body).font(.subheadline).textSelection(.enabled)
                if let url = item.downloadURL, let version = item.version {
                    Link(destination: url) {
                        Text("下载 IPA · \(version)").font(.headline).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(MailStyle.green, in: RoundedRectangle(cornerRadius: 12))
                    }
                    Text("下载后请用 SideStore 或 iLoader 签名安装。").font(.caption).foregroundStyle(Theme.muted)
                }
            } else {
                Text(verbatim: item.body).lineLimit(2).font(.subheadline).foregroundStyle(Theme.muted)
                    .onTapGesture { expanded.insert(item.id); InboxEntry.markRead(item.id) }
            }
        }
        .padding(item.version == nil ? 0 : 15)
        .background(item.version == nil ? Color.clear : MailStyle.faint, in: RoundedRectangle(cornerRadius: 15))
    }

    @MainActor private func refresh() async {
        guard !checking else { return }
        checking = true
        status = ""
        if !(await DeviceManagement.shared.refreshInbox()) {
            status = "暂时无法连接，已保留上次的消息。"
        }
        checking = false
    }
}

private struct DeveloperConversation: View {
    @Binding var draft: String
    let compact: Bool
    @Environment(\.scenePhase) private var phase
    @AppStorage(DeveloperAPI.unreadKey) private var unread = 0
    @State private var rows: [ChatEntry] = []
    @State private var nonce = UUID().uuidString
    @State private var lastAttempt = ""
    @State private var busy = false
    @State private var sending = false
    @State private var hasMore = false
    @State private var error = ""
    @State private var visible = false
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 9) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 17) {
                        if hasMore {
                            Button("查看更早消息") { Task { await load(before: rows.first?.id) } }
                                .foregroundStyle(MailStyle.green).font(.subheadline)
                        }
                        if rows.isEmpty {
                            Text(busy ? "正在连接…" : "有问题或建议？写给开发者吧。")
                                .font(.subheadline).foregroundStyle(Theme.muted).padding(.top, compact ? 4 : 36)
                        }
                        ForEach(rows) { row in
                            let mine = row.sender == "user"
                            VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
                                Text((mine ? "我" : "开发者") + " · " + row.time)
                                    .font(.caption).foregroundStyle(Theme.muted)
                                Text(verbatim: row.text).font(.system(size: 15)).textSelection(.enabled)
                                    .foregroundStyle(mine ? Color.white : Theme.ink)
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .background(mine ? MailStyle.green : MailStyle.mist,
                                                in: RoundedRectangle(cornerRadius: 13))
                            }
                            .padding(mine ? .leading : .trailing, 26)
                            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
                            .id(row.id)
                        }
                    }.padding(.vertical, 5)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: rows.last?.id) { id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .refreshable { await load() }
            }
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
            HStack(spacing: 8) {
                TextField("写给开发者…", text: $draft, axis: .vertical)
                    .lineLimit(compact ? 1...2 : 2...4).textFieldStyle(.plain).disabled(sending)
                    .padding(10).overlay(RoundedRectangle(cornerRadius: 12).stroke(MailStyle.green.opacity(0.26)))
                Button(sending ? "发送中" : "发送") { Task { await load(send: true) } }
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(MailStyle.green, in: Capsule())
                    .disabled(busy || trimmed.isEmpty || trimmed.utf16.count > 1500)
            }
            if !compact || trimmed.utf16.count > 1500 {
                Text(trimmed.utf16.count > 1500 ? "每条最多 1500 字" : "请勿发送密码或验证码。")
                    .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await load()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { break }
            }
        }
    }

    @MainActor private func load(send: Bool = false, before: Int? = nil) async {
        guard !busy, !send || !trimmed.isEmpty else { return }
        busy = true
        sending = send
        defer { busy = false; sending = false }
        let value = trimmed
        if send && lastAttempt != value { lastAttempt = value; nonce = UUID().uuidString }
        do {
            let page = try await DeveloperAPI.exchange(text: send ? value : nil, nonce: nonce, before: before)
            if send { draft = ""; lastAttempt = "" }
            if before != nil || rows.isEmpty { hasMore = page.has_more }
            let seen = Set(rows.map(\.id))
            let added = page.messages.filter { !seen.contains($0.id) }
            if before != nil { rows.insert(contentsOf: added, at: 0) }
            else { rows.append(contentsOf: added) }
            error = ""
            guard before == nil, visible, phase == .active, !Task.isCancelled else { return }
            unread = page.unread
            if page.unread > 0, let end = rows.last?.id {
                if let ack = try? await DeveloperAPI.exchange(read: end) { unread = ack.unread }
            }
        } catch {
            if !Task.isCancelled { self.error = send ? "发送失败，文字已保留。请稍后重试。" : "连接失败，请下拉刷新。" }
        }
    }
}

struct SaveVideoButton: View {
    @EnvironmentObject private var store: VideoStore
    let video: Video
    var compact = false
    var onPicker: (Bool) -> Void = { _ in }
    @State private var picking = false
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        let saved = store.folders.contains { store.contains(video, in: $0.id) }
        Button {
            onPicker(true)
            picking = true
        } label: {
            Label(saved ? "已收藏" : "加入收藏", systemImage: saved ? "star.fill" : "star")
                .font(.system(size: compact ? 14 : 16, weight: .semibold))
                .foregroundStyle(compact && saved ? Color.yellow : Color.white)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 44 : 48)
                .background(compact ? Color.clear : (saved ? MailStyle.green : Theme.coral), in: RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
        }
        .layoutPriority(1)
        .sheet(isPresented: $picking, onDismiss: { onPicker(false) }) {
            NavigationStack {
                List {
                    Section {
                        if store.folders.isEmpty {
                            Button { create("默认收藏") } label: { Label("默认收藏", systemImage: "star") }
                        }
                        ForEach(store.folders) { folder in
                            let included = store.contains(video, in: folder.id)
                            Button {
                                store.add(video, to: folder.id)
                                picking = false
                            } label: {
                                HStack {
                                    Label(folder.name, systemImage: included ? "star.fill" : "star")
                                    Spacer()
                                    if included { Image(systemName: "checkmark") }
                                }
                            }.disabled(included)
                        }
                        Button { name = ""; creating = true } label: { Label("新建收藏", systemImage: "plus") }
                    } header: { Text(verbatim: video.title).textCase(nil) }
                }
                .navigationTitle("加入收藏").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { picking = false } } }
                .alert("新建收藏", isPresented: $creating) {
                    TextField("收藏名称", text: $name)
                    Button("创建并收藏") { create(name) }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("取消", role: .cancel) {}
                }
            }
            .presentationDetents([.medium, .large]).tint(MailStyle.green)
        }
    }

    private func create(_ name: String) {
        if let id = store.createFolder(name) {
            store.add(video, to: id)
            picking = false
        }
    }
}

struct DetailView: View {
    let video: Video
    var returnTitle = "返回搜索结果"
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VideoStore
    @State private var episodes: [Episode] = []
    @State private var selectedEpisode: Episode?
    @State private var isLoading = true
    @State private var message = ""
    private let columns = [GridItem(.adaptive(minimum: 54, maximum: 54), spacing: 27)]

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button(returnTitle) { dismiss() }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Theme.teal, in: RoundedRectangle(cornerRadius: 16))
                    Text(video.title)
                        .font(.system(size: 23))
                        .foregroundStyle(Theme.ink)
                    let subtitle = [video.year, video.remarks].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                    }
                    SaveVideoButton(video: video)
                    if isLoading {
                        ProgressView().tint(Theme.teal)
                    } else if !episodes.isEmpty {
                        Text("选择剧集（\(episodes.count)）")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 27) {
                            ForEach(episodes.indices, id: \.self) { index in
                                let episode = episodes[index]
                                Button { selectedEpisode = episode } label: {
                                    Text(String(format: "%02d", index + 1))
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundStyle(Theme.ink)
                                        .frame(width: 54, height: 54)
                                        .background(.white.opacity(0.74), in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.7)))
                                }
                                .accessibilityLabel(episode.name)
                            }
                        }
                    } else {
                        Text(message)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.ink)
                    }
                }
                .padding(18)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $selectedEpisode) { episode in
            PlayerScreen(video: video, episode: episode)
        }
        .task {
            guard await DeviceManagement.shared.canUse() else {
                isLoading = false
                message = "此设备已被停用"
                return
            }
            guard UsageWindow.isActive() else {
                isLoading = false
                message = "网络不可用"
                return
            }
            do {
                episodes = try await VideoAPI.episodes(for: video)
                message = episodes.isEmpty ? "此片源没有可直接播放的地址，请尝试其他影片。" : ""
            } catch {
                message = "加载失败，请检查网络或片源"
            }
            isLoading = false
        }
    }
}

struct FavoritesView: View {
    @EnvironmentObject private var store: VideoStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmingClear = false
    @State private var showingNewFolder = false
    @State private var folderName = ""

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button("返回设置") { dismiss() }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Theme.teal, in: RoundedRectangle(cornerRadius: 16))
                    HStack {
                        Text("我的收藏")
                            .font(.system(size: 23, weight: .bold))
                        Spacer()
                        if !store.folders.isEmpty {
                            if editing {
                                Button("全部删除") { confirmingClear = true }
                                    .foregroundStyle(Theme.muted)
                                Button("完成") { editing = false }
                            } else {
                                Button { editing = true } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("编辑收藏")
                            }
                        }
                    }
                    .foregroundStyle(Theme.ink)
                    Button("＋ 新建收藏") {
                        folderName = ""
                        showingNewFolder = true
                    }
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Theme.teal, in: RoundedRectangle(cornerRadius: 15))

                    ForEach(store.folders) { folder in
                        HStack {
                            NavigationLink(destination: FolderView(folderID: folder.id)) {
                                Text(folder.name + "（\(folder.videos.count)）")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .disabled(editing)
                            if editing {
                                Button {
                                    store.deleteFolder(folder.id)
                                    if store.folders.isEmpty { editing = false }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 13))
                                        .frame(width: 36, height: 44)
                                }
                                .accessibilityLabel("删除" + folder.name)
                            }
                        }
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(18)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("新建收藏", isPresented: $showingNewFolder) {
            TextField("收藏名称", text: $folderName)
            Button("创建") { _ = store.createFolder(folderName) }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) { }
        }
        .confirmationDialog("删除全部收藏及其中的影片？", isPresented: $confirmingClear) {
            Button("全部删除", role: .destructive) {
                store.clearFolders()
                editing = false
            }
        }
    }
}

struct FolderView: View {
    let folderID: UUID
    @EnvironmentObject private var store: VideoStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmingClear = false

    private var folder: FavoriteFolder? { store.folders.first { $0.id == folderID } }

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Button("返回我的收藏") { dismiss() }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Theme.teal, in: RoundedRectangle(cornerRadius: 16))
                    if let folder {
                        HStack {
                            Text(folder.name)
                                .font(.system(size: 23, weight: .bold))
                            Spacer()
                            if !folder.videos.isEmpty {
                                if editing {
                                    Button("全部删除") { confirmingClear = true }
                                        .foregroundStyle(Theme.muted)
                                    Button("完成") { editing = false }
                                } else {
                                    Button { editing = true } label: {
                                        Image(systemName: "trash").frame(width: 44, height: 44)
                                    }
                                    .accessibilityLabel("编辑收藏视频")
                                }
                            }
                        }
                        .foregroundStyle(Theme.ink)
                        if folder.videos.isEmpty {
                            Text("还没有收藏的视频")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.muted)
                        }
                        ForEach(folder.videos) { video in
                            HStack {
                                NavigationLink(destination: DetailView(video: video, returnTitle: "返回收藏列表")) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(video.title).font(.system(size: 16, weight: .medium))
                                        if !video.details.isEmpty {
                                            Text(video.details)
                                                .font(.system(size: 13))
                                                .foregroundStyle(Theme.muted)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .disabled(editing)
                                if editing {
                                    Button {
                                        store.remove(video, from: folderID)
                                        if store.folders.first(where: { $0.id == folderID })?.videos.isEmpty == true {
                                            editing = false
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 13))
                                            .frame(width: 36, height: 44)
                                    }
                                    .accessibilityLabel("删除" + video.title)
                                }
                            }
                            .foregroundStyle(Theme.ink)
                            .padding(14)
                            .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding(18)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("清空这项收藏中的影片？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                if let folder {
                    for video in folder.videos { store.remove(video, from: folderID) }
                }
                editing = false
            }
        }
    }
}
