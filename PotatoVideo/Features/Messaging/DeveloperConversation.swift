import SwiftUI

struct DeveloperConversation: View {
    @Binding var draft: String
    let compact: Bool
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = ConversationModel()
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 9) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 17) {
                        if model.hasMore {
                            Button("查看更早消息") { Task { await model.loadEarlier() } }
                                .foregroundStyle(MailStyle.green).font(.subheadline)
                        }
                        if model.rows.isEmpty {
                            Text(model.busy ? "正在连接…" : "有问题或建议？写给开发者吧。")
                                .font(.subheadline).foregroundStyle(Theme.muted).padding(.top, compact ? 4 : 36)
                        }
                        ForEach(model.rows) { row in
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
                .onChange(of: model.rows.last?.id) { id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .refreshable { await model.refresh() }
            }
            if !model.error.isEmpty { Text(model.error).font(.footnote).foregroundStyle(.red) }
            HStack(spacing: 8) {
                TextField("写给开发者…", text: $draft, axis: .vertical)
                    .lineLimit(compact ? 1...2 : 2...4).textFieldStyle(.plain).disabled(model.sending)
                    .padding(10).overlay(RoundedRectangle(cornerRadius: 12).stroke(MailStyle.green.opacity(0.26)))
                Button(model.sending ? "发送中" : "发送") { Task { await send() } }
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(MailStyle.green, in: Capsule())
                    .disabled(!model.canSend(draft))
            }
            if !compact || trimmed.utf16.count > ConversationModel.limit {
                Text(trimmed.utf16.count > ConversationModel.limit ? "每条最多 1500 字" : "请勿发送密码或验证码。")
                    .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { model.active = phase == .active }
        .onChange(of: phase) { model.active = $0 == .active }
        .onDisappear { model.active = false }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refresh()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { break }
            }
        }
    }

    private func send() async {
        let submitted = draft
        if await model.send(submitted), draft == submitted { draft = "" }
    }
}
