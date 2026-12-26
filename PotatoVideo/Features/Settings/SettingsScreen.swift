import SwiftUI

struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var favorites: FavoritesStore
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
        let total = Set(favorites.folders.flatMap { $0.videos.map(\.id) }).count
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
