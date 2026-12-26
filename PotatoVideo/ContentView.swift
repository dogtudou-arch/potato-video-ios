import SwiftUI

enum Theme {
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
    @State private var chartIndex = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                FrostedBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 4) {
                            Color.clear.frame(width: 48, height: 48).accessibilityHidden(true)
                            Spacer(minLength: 0)
                            HStack(spacing: 8) {
                                Image("Dog").resizable().scaledToFill()
                                    .frame(width: 52, height: 52)
                                    .clipShape(Circle())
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
                                .padding(.leading, 15)
                                .padding(.trailing, store.query.isEmpty ? 15 : 48)
                                .frame(height: 54)
                                .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                                .overlay(alignment: .trailing) {
                                    if !store.query.isEmpty {
                                        Button {
                                            store.query = ""
                                            searchFocused = true
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 19))
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, Color(white: 0.6))
                                                .frame(width: 48, height: 54)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("清空搜索内容")
                                    }
                                }
                                .onChange(of: store.query) { value in
                                    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.clearSearch()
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
                        } else {
                            WeeklyCharts(selected: $chartIndex) { title in
                                searchFocused = false
                                store.search(title)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 36)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索结果")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button("返回榜单") { searchFocused = false; store.query = ""; store.clearSearch() }
                    .font(.subheadline.bold()).foregroundStyle(MailStyle.green)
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
                ForEach(store.resultGroups) { group in
                    let video = group.preferred
                    HStack(spacing: 10) {
                        NavigationLink(destination: DetailView(video: video, alternatives: group.videos)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(video.title)
                                    .font(.system(size: 16, weight: .semibold))
                                if !video.details.isEmpty {
                                    Text(video.details)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        SourceButton(video: video, options: group.videos) { selected, _ in
                            store.rememberSource(selected, in: group)
                        }
                    }
                    .padding(.horizontal, 15).padding(.vertical, 14)
                    .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16))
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
    @AppStorage(DeveloperAPI.unreadKey) private var replies = 0
    @AppStorage(InboxEntry.key) private var saved = Data()
    var body: some View {
        let pending = replies > 0 || InboxEntry.items(saved).contains { !$0.read }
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
        .accessibilityLabel(pending ? "设置，有未读消息或更新" : "设置").buttonStyle(.plain)
    }
}

private struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VideoStore
    @AppStorage(InboxEntry.key) private var saved = Data()
    @AppStorage(DeveloperAPI.unreadKey) private var replies = 0
    @ObservedObject private var library = LocalLibrary.shared
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var panel: SettingsPanel?
    @State private var draft = ""

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let entries = InboxEntry.items(saved)
        let newVersion = entries.compactMap(\.version).first
        let unread = entries.filter { !$0.read }.count
        let hint = unread > 0 ? "\(unread) 条未读" : (newVersion.map { "新版本 " + $0 } ?? version)
        let total = Set(store.folders.flatMap { $0.videos.map(\.id) }).count
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        BackArrow(label: "返回首页") { dismiss() }
                        Text("设置").font(.title2.bold())
                    }.padding(.bottom, 8)
                    VStack(spacing: 0) {
                        NavigationLink(destination: FavoritesView()) {
                            row("star.fill", "我的收藏", "\(total) 部", .orange, true)
                        }
                        Divider().padding(.leading, 62)
                        NavigationLink(destination: WatchHistory()) {
                            row("clock.arrow.circlepath", "观看历史", "\(library.recent.count) 部", .blue, true)
                        }
                        Divider().padding(.leading, 62)
                        NavigationLink(destination: DownloadList()) {
                            row("arrow.down.to.line", "下载管理", "\(downloads.items.count) 项", .indigo, true)
                        }
                        Divider().padding(.leading, 62)
                        Button { panel = .updates } label: {
                            row("arrow.down.circle.fill", "版本更新", hint, MailStyle.green, true)
                        }
                        Divider().padding(.leading, 62)
                        Button { panel = .conversation } label: {
                            row("bubble.left.and.bubble.right.fill", "与开发者对话",
                                replies > 0 ? "\(replies) 条未读" : "", .purple, true)
                        }
                        Divider().padding(.leading, 62)
                        NavigationLink(destination: AboutScreen()) {
                            row("info.circle", "关于软件", "", .teal, true)
                        }
                    }.background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 20))
                }
                .foregroundStyle(Theme.ink).buttonStyle(.plain).padding(18)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .disabled(panel != nil).accessibilityHidden(panel != nil)
        .overlay {
            if let panel {
                SettingsPanelView(panel: panel, draft: $draft) { self.panel = nil }
            }
        }
    }

    private func row(_ icon: String, _ title: String, _ value: String, _ tint: Color, _ linked: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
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

private struct AboutScreen: View {
    @Environment(\.dismiss) private var dismiss
    private let localData = [
        "搜索记录", "当前观看内容", "观看历史及播放进度", "个人收藏及收藏内容", "离线下载记录及文件"
    ]

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        BackArrow(label: "返回设置") { dismiss() }
                        Text("关于土豆视频").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        Text("本软件基于公开的开源项目进行二次开发和封装，希望自己和身边的朋友能有一个简单、免费的观影工具。")
                        Text("由于软件具有较高的可移植性，安装包容易被复制和转发。为避免软件被大范围传播，开发者保留必要的设备管理权限，包括设备的启用和停用。")
                        Divider()
                        Label("你的观影数据保留在本机", systemImage: "lock.shield")
                            .font(.headline).foregroundStyle(MailStyle.green)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(localData, id: \.self) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("•").foregroundStyle(MailStyle.green).accessibilityHidden(true)
                                    Text(item)
                                }
                            }
                        }
                        Text("以上个人观影数据均不会以任何方式或途径上传到开发者的管理后台。").fontWeight(.medium)
                        Divider()
                        Text("为避免误停用你的设备，建议你通过「与开发者对话」告知你的姓名或昵称，以及获取本软件的途径，以便开发者核实后将你的设备加入白名单。")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .lineSpacing(5).padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 20))
                }
                .foregroundStyle(Theme.ink).padding(18)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct BackArrow: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left").font(.headline).foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42).background(.white.opacity(0.85), in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

enum MailStyle {
    static let green = Color(red: 0, green: 0.46, blue: 0.35)
    static let faint = Color(red: 0.91, green: 0.97, blue: 0.94)
    static let mist = Color(red: 0.94, green: 0.96, blue: 0.955)
}

private enum SettingsPanel: String {
    case updates = "版本更新"
    case conversation = "与开发者对话"
}

private struct SettingsPanelView: View {
    let panel: SettingsPanel
    @Binding var draft: String
    let close: () -> Void
    @AppStorage(InboxEntry.key) private var saved = Data()
    @State private var checking = false
    @State private var status = ""
    @State private var expanded = Set<String>()

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.height < 440
            ZStack {
                Color(red: 0.04, green: 0.11, blue: 0.12).opacity(0.46)
                    .ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true)
                VStack(spacing: compact ? 6 : 15) {
                    HStack {
                        Text(panel.rawValue).font(.system(size: 19, weight: .bold))
                        Spacer()
                        Button(action: close) {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.muted).frame(width: 36, height: 36)
                                .background(MailStyle.mist, in: Circle())
                        }.accessibilityLabel("关闭")
                    }
                    switch panel {
                    case .updates:
                        feed(InboxEntry.items(saved)).task { await refresh() }
                    case .conversation:
                        DeveloperConversation(draft: $draft, compact: compact)
                    }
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
    }

    private func feed(_ entries: [InboxEntry]) -> some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                        Text((Bundle.main.object(forInfoDictionaryKey: "PotatoTrial") as? String) ?? "当前版本 · \(platform) \(version)").font(.subheadline)
                        Spacer(minLength: 4)
                        Button(checking ? "检查中…" : "检查新版本") { Task { await refresh() } }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(MailStyle.green)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(MailStyle.faint, in: Capsule()).disabled(checking)
                }
                if !status.isEmpty {
                    Text(status).font(.subheadline).foregroundStyle(Theme.muted)
                } else if !checking {
                    Text(entries.contains(where: { $0.version != nil }) ? "有新版本可用" : "暂无可用更新")
                        .font(.subheadline).foregroundStyle(MailStyle.green)
                }
                if entries.isEmpty {
                    Divider()
                    Text("暂无推送消息").foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                ForEach(entries) { item in
                    if item.version == nil { Divider() }
                    notice(item)
                }
                Text("更新由你选择安装。")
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
    @State private var picking = false
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        let saved = store.folders.contains { store.contains(video, in: $0.id) }
        Button { picking = true } label: {
            Label(saved ? "已收藏" : "加入收藏", systemImage: saved ? "star.fill" : "star")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(saved ? MailStyle.green : Theme.coral, in: RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
        }
        .layoutPriority(1)
        .sheet(isPresented: $picking) {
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
    @State private var video: Video
    @State private var requested: Video
    @State private var alternatives: [Video]
    let returnTitle: String
    private let folderID: UUID?

    init(video: Video, alternatives: [Video] = [], returnTitle: String = "返回搜索结果", folderID: UUID? = nil) {
        let selected = alternatives.isEmpty ? VideoGroup.savedChoice(for: video) ?? video : video
        _video = State(initialValue: selected)
        _requested = State(initialValue: selected)
        _alternatives = State(initialValue: alternatives.isEmpty ? [video] : alternatives)
        self.returnTitle = returnTitle
        self.folderID = folderID
    }

    private var options: [Video] {
        VideoGroup.containing(video, in: alternatives + store.results).videos
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VideoStore
    @State private var episodes: [Episode] = []
    @State private var selectedEpisode: Episode?
    @State private var pickingDownloads = false
    @State private var isLoading = true
    @State private var message = ""
    private let columns = [GridItem(.adaptive(minimum: 54, maximum: 54), spacing: 27)]

    // Resolve the saved labels against the active source, including after a switch.
    private func markedIndices(for keys: Set<String>) -> [Int] {
        var remaining = keys
        return episodes.indices.filter { remaining.remove(VideoGroup.bookmarkKey(episodes[$0])) != nil }
    }

    @ViewBuilder private var markedEpisodes: some View {
        if let folderID, let folder = store.folders.first(where: { $0.id == folderID }) {
            let keys = folder.markedEpisodeKeys(for: video)
            if !keys.isEmpty {
                let indices = markedIndices(for: keys)
                VStack(alignment: .leading, spacing: 10) {
                    Label("已收藏的剧集（\(keys.count)）", systemImage: "star.fill")
                        .font(.headline).foregroundStyle(MailStyle.green)
                    if !indices.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 10) {
                                ForEach(indices, id: \.self) { index in
                                    let episode = episodes[index]
                                    let title = episode.name.isEmpty ? "第\(index + 1)集" : episode.name
                                    Button { selectedEpisode = episode } label: {
                                        Label(title, systemImage: "play.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(MailStyle.green)
                                            .padding(.horizontal, 14).frame(minHeight: 44)
                                            .background(.white.opacity(0.88), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("播放" + title)
                                }
                            }
                        }
                    }
                    if indices.count < keys.count {
                        Text("有 \(keys.count - indices.count) 集在当前片源中找不到，可尝试切换片源。")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        BackArrow(label: returnTitle) { dismiss() }
                        Text(video.title).font(.title2.bold()).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 8) {
                        Text(video.details).font(.system(size: 14)).foregroundStyle(Theme.muted)
                        Spacer(minLength: 0)
                        SourceButton(video: video, options: options, discover: true) { selected, choices in
                            alternatives = choices
                            requested = selected
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                    if !message.isEmpty {
                        Text(message).font(.subheadline).foregroundStyle(Theme.ink)
                    }
                    SaveVideoButton(video: video)
                    if isLoading {
                        ProgressView().tint(Theme.teal)
                    } else if !episodes.isEmpty {
                        markedEpisodes
                        Button { pickingDownloads = true } label: {
                            Label("下载选集", systemImage: "arrow.down.to.line").font(.headline)
                                .foregroundStyle(MailStyle.green).padding(12).background(.white.opacity(0.82), in: Capsule())
                        }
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
                    }
                }
                .padding(18)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $pickingDownloads) { DownloadPicker(video: video, episodes: episodes) }
        .fullScreenCover(item: $selectedEpisode) { episode in
            PlayerScreen(video: video, episode: episode, episodes: episodes, alternatives: options) { choice, available, all in
                video = choice
                episodes = available
                alternatives = all
                message = ""
                requested = choice
            }
        }
        .task(id: requested.id) {
            let target = requested
            if target.id == video.id && !episodes.isEmpty { isLoading = false; return }
            isLoading = true
            message = ""
            do {
                let list = try await VideoAPI.episodes(for: target)
                try Task.checkCancellation()
                guard target.id == requested.id else { return }
                guard !list.isEmpty else { throw VideoAPI.Failure.invalidResponse }
                if target.id != video.id {
                    store.rememberSource(target, in: VideoGroup.containing(target, in: options))
                }
                video = target
                episodes = list
            } catch {
                guard !Task.isCancelled, target.id == requested.id else { return }
                requested = video
                message = episodes.isEmpty ? "片源加载失败，请尝试切换片源。" : "新片源加载失败，已保留原片源。"
            }
            isLoading = false
        }
    }
}

private struct CollectionPage<Items: View>: View {
    let title: String
    let backLabel: String
    let empty: Bool
    @Binding var editing: Bool
    var create: (() -> Void)? = nil
    let clear: () -> Void
    @ViewBuilder let items: () -> Items
    @Environment(\.dismiss) private var dismiss

    private var columns: [GridItem] {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return [GridItem(.adaptive(minimum: 158, maximum: 216), spacing: 14)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)
    }

    var body: some View {
        ZStack {
            FrostedBackground()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    BackArrow(label: backLabel) { dismiss() }
                    Text(verbatim: title).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if !empty {
                        if editing {
                            Button(action: clear) {
                                Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44)
                            }.accessibilityLabel("全部删除")
                        }
                        Button(editing ? "完成" : "编辑") { editing.toggle() }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(editing ? MailStyle.green : Theme.ink)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    if let create, !editing {
                        Button(action: create) {
                            Image(systemName: "plus").font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 40, height: 40)
                                .background(MailStyle.green, in: Circle())
                                .frame(width: 44, height: 44).contentShape(Circle())
                        }.accessibilityLabel("新建收藏")
                    }
                }
                .padding(.horizontal, 18).padding(.top, 18)
                if empty {
                    VStack(spacing: 12) {
                        Image(systemName: create == nil ? "film" : "star")
                            .font(.system(size: 34, weight: .medium)).foregroundStyle(MailStyle.green)
                            .frame(width: 76, height: 76).background(.white.opacity(0.78), in: Circle())
                        Text(create == nil ? "还没有收藏的影片" : "还没有收藏").font(.headline)
                        Text(create == nil ? "在影片详情里点「加入收藏」" : "点右上角的 + 新建收藏")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) { items() }
                            .padding(.horizontal, 18).padding(.vertical, 8)
                    }
                }
            }
            .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Theme.ink).buttonStyle(.plain)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct CollectionTile: View {
    let title: String
    let description: String
    let index: Int
    let isVideo: Bool
    private static let accents = [
        Color(red: 0.04, green: 0.53, blue: 0.44), Color(red: 0.89, green: 0.39, blue: 0.24),
        Color(red: 0.30, green: 0.46, blue: 0.78), Color(red: 0.53, green: 0.40, blue: 0.74)
    ]
    private var accent: Color { Self.accents[index % Self.accents.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [accent.opacity(0.10), accent.opacity(0.24)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RoundedRectangle(cornerRadius: 11).fill(accent.opacity(0.30))
                    .frame(width: 56, height: 54).rotationEffect(.degrees(-12)).offset(x: -5, y: -3)
                RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.95))
                    .frame(width: 56, height: 54).rotationEffect(.degrees(-5)).offset(y: -1)
                RoundedRectangle(cornerRadius: 11).fill(accent.gradient).frame(width: 56, height: 50)
                    .overlay {
                        Image(systemName: isVideo ? "play.fill" : "star.fill")
                            .font(.system(size: 23, weight: .semibold)).foregroundStyle(.white)
                    }
                    .shadow(color: accent.opacity(0.20), radius: 5, y: 4)
                    .offset(x: 3, y: 4)
            }
            .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.system(size: 18, weight: .semibold))
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Text(verbatim: description).font(.system(size: 14)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }.foregroundStyle(Theme.muted)
            }.padding(.horizontal, 8).padding(.top, 11).padding(.bottom, 9)
        }
        .padding(5).background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct EditableTile<Destination: View>: View {
    let tile: CollectionTile
    let editing: Bool
    let remove: () -> Void
    @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination()) { tile }
            .disabled(editing)
            .overlay(alignment: .topTrailing) {
                if editing {
                    Button(action: remove) {
                        Image(systemName: "minus.circle.fill").font(.system(size: 25))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("删除" + tile.title)
                }
            }
    }
}

struct FavoritesView: View {
    @EnvironmentObject private var store: VideoStore
    @State private var editing = false
    @State private var confirmingClear = false
    @State private var showingNewFolder = false
    @State private var folderName = ""
    @State private var removing: FavoriteFolder?

    var body: some View {
        CollectionPage(title: "我的收藏", backLabel: "返回设置", empty: store.folders.isEmpty,
                       editing: $editing, create: { folderName = ""; showingNewFolder = true },
                       clear: { confirmingClear = true }) {
            ForEach(Array(store.folders.enumerated()), id: \.element.id) { index, folder in
                EditableTile(tile: CollectionTile(title: folder.name, description: "\(folder.videos.count) 部影片",
                                                index: index, isVideo: false),
                             editing: editing, remove: { removing = folder }) {
                    FolderView(folderID: folder.id)
                }
            }
        }
        .alert("新建收藏", isPresented: $showingNewFolder) {
            TextField("收藏名称", text: $folderName)
            Button("创建") { _ = store.createFolder(folderName) }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) { }
        }
        .alert("删除收藏？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { folder in
            Button("删除", role: .destructive) {
                store.deleteFolder(folder.id)
                if store.folders.isEmpty { editing = false }
            }
            Button("取消", role: .cancel) { }
        } message: { folder in Text("将删除「\(folder.name)」和其中的收藏记录。") }
        .confirmationDialog("删除全部收藏及其中的影片？", isPresented: $confirmingClear) {
            Button("全部删除", role: .destructive) { store.clearFolders(); editing = false }
        }
    }
}

struct FolderView: View {
    let folderID: UUID
    @EnvironmentObject private var store: VideoStore
    @State private var editing = false
    @State private var confirmingClear = false
    @State private var removing: Video?
    private var folder: FavoriteFolder? { store.folders.first { $0.id == folderID } }

    var body: some View {
        let videos = folder?.videos ?? []
        CollectionPage(title: folder?.name ?? "收藏", backLabel: "返回我的收藏", empty: videos.isEmpty,
                       editing: $editing, clear: { confirmingClear = true }) {
            ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                let count = folder?.markedEpisodeKeys(for: video).count ?? 0
                let details = video.details.isEmpty ? video.source.name : video.details
                EditableTile(tile: CollectionTile(title: video.title,
                                                description: count > 0 ? "已收藏 \(count) 集" : details,
                                                index: index, isVideo: true),
                             editing: editing, remove: { removing = video }) {
                    DetailView(video: video, returnTitle: "返回收藏列表", folderID: folderID)
                }
            }
        }
        .alert("移除影片？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { video in
            Button("移除", role: .destructive) {
                store.remove(video, from: folderID)
                if folder?.videos.isEmpty != false { editing = false }
            }
            Button("取消", role: .cancel) { }
        } message: { video in Text("将「\(video.title)」从这项收藏移除。") }
        .confirmationDialog("清空这项收藏中的影片？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                for video in videos { store.remove(video, from: folderID) }
                editing = false
            }
        }
    }
}
