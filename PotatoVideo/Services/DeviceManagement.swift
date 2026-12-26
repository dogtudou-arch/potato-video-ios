import Foundation

actor DeviceManagement {
    static let shared = DeviceManagement()
    private let endpoint = URL(string: "https://rui.tail735079.ts.net/potato/api/check")!
    private var inboxRevision = 0
    private var lastCheck: Date?
    private var inFlight: Task<Bool, Never>?
    private var allowed = !UserDefaults.standard.bool(forKey: "management_disabled")

    func refreshInbox() async -> Bool {
        let previous = inboxRevision
        _ = await canUse(force: true)
        return inboxRevision != previous
    }

    func canUse(force: Bool = false) async -> Bool {
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 300 { return allowed }
        if let inFlight {
            let result = await inFlight.value
            if force { return await refresh() }
            return result
        }
        let task = Task { await refresh() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func refresh(confirmDelivery: Bool = true) async -> Bool {
        guard let device = await DeviceIdentity.current() else { return allowed }
        let defaults = UserDefaults.standard
        let inbox = InboxEntry.items()
        let payload: [String: Any] = [
            "inbox": 1, "received_ids": inbox.map(\.id), "read_ids": inbox.filter(\.read).map(\.id),
            "platform": device.platform,
            "device_id": device.deviceID, "app_id": device.appID,
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            "model": device.model, "os_version": device.osVersion,
            "presence": defaults.string(forKey: "management_presence") ?? "foreground",
            "chat_key": DeveloperAPI.key
        ]
        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 8)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let active = result["active"] as? Bool else { return allowed }
            allowed = active
            lastCheck = Date()
            UserDefaults.standard.set(!active, forKey: "management_disabled")
            if let unread = result["chat_unread"] as? Int {
                UserDefaults.standard.set(unread, forKey: DeveloperAPI.unreadKey)
            }
            if let messages = result["notices"] as? [[String: Any]],
               let encoded = try? JSONSerialization.data(withJSONObject: messages) {
                await InboxEntry.receive(encoded)
                inboxRevision += 1
                if confirmDelivery && result["ack_required"] as? Bool == true {
                    return await refresh(confirmDelivery: false)
                }
            }
        } catch { /* Keep the last confirmed status until the server is reachable. */ }
        return allowed
    }
}
