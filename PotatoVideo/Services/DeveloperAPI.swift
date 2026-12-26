import Foundation

struct ChatEntry: Identifiable, Decodable {
    let id: Int
    let sender: String
    let text: String
    let sent_at: String

    var time: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: sent_at)?.formatted(date: .abbreviated, time: .shortened) ?? ""
    }
}

struct ChatPage: Decodable {
    let messages: [ChatEntry]
    let unread: Int
    let has_more: Bool
}

enum DeveloperAPI {
    static let unreadKey = "developer_chat_unread"
    static let key: String = {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: "developer_chat_key") { return value }
        let value = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(value, forKey: "developer_chat_key")
        return value
    }()

    @MainActor static func exchange(text: String? = nil, nonce: String? = nil, before: Int? = nil,
                                    read: Int? = nil, retry: Bool = true) async throws -> ChatPage {
        guard let device = DeviceIdentity.current() else { throw URLError(.userAuthenticationRequired) }
        var payload: [String: Any] = [
            "platform": device.platform,
            "device_id": device.deviceID, "app_id": device.appID, "chat_key": key
        ]
        if let text, let nonce { payload["text"] = text; payload["nonce"] = nonce }
        if let before { payload["before"] = before }
        if let read { payload["read_to"] = read; payload["ack_only"] = true }
        var request = URLRequest(url: URL(string: "https://rui.tail735079.ts.net/potato/api/chat")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 409 && retry {
            _ = await DeviceManagement.shared.canUse(force: true)
            return try await exchange(text: text, nonce: nonce, before: before, read: read, retry: false)
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(ChatPage.self, from: data)
    }
}
