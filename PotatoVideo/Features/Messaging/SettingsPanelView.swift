import SwiftUI

enum SettingsPanel: String {
    case updates = "版本更新"
    case conversation = "与开发者对话"
}

struct SettingsPanelView: View {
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
