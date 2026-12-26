import Combine
import Foundation

@MainActor
final class ConversationModel: ObservableObject {
    static let limit = 1500
    @Published private(set) var rows: [ChatEntry] = []
    @Published private(set) var busy = false
    @Published private(set) var sending = false
    @Published private(set) var hasMore = false
    @Published private(set) var error = ""

    var active = false
    private var nonce = UUID().uuidString
    private var lastAttempt = ""

    func canSend(_ draft: String) -> Bool {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !busy && !value.isEmpty && value.utf16.count <= Self.limit
    }

    func send(_ draft: String) async -> Bool {
        guard canSend(draft) else { return false }
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep the same nonce when retrying a failed send.
        if lastAttempt != value {
            lastAttempt = value
            nonce = UUID().uuidString
        }
        return await exchange(text: value)
    }

    func loadEarlier() async {
        guard hasMore, let first = rows.first else { return }
        _ = await exchange(before: first.id)
    }

    func refresh() async {
        _ = await exchange()
    }

    private func exchange(text: String? = nil, before: Int? = nil) async -> Bool {
        guard !busy, !Task.isCancelled else { return false }
        busy = true
        sending = text != nil
        defer { busy = false; sending = false }
        do {
            let page = try await DeveloperAPI.exchange(text: text, nonce: nonce, before: before)
            if text != nil { lastAttempt = "" }
            if before != nil || rows.isEmpty { hasMore = page.has_more }
            var seen = Set(rows.map(\.id))
            let added = page.messages.filter { seen.insert($0.id).inserted }
            if before != nil { rows.insert(contentsOf: added, at: 0) }
            else { rows.append(contentsOf: added) }
            error = ""
            if before == nil && active && !Task.isCancelled {
                UserDefaults.standard.set(page.unread, forKey: DeveloperAPI.unreadKey)
                if page.unread > 0, let end = rows.last?.id,
                   let ack = try? await DeveloperAPI.exchange(read: end), active, !Task.isCancelled {
                    UserDefaults.standard.set(ack.unread, forKey: DeveloperAPI.unreadKey)
                }
            }
            return true
        } catch {
            if !Task.isCancelled { self.error = text != nil ? "发送失败，文字已保留。请稍后重试。" : "连接失败，请下拉刷新。" }
            return false
        }
    }
}
