import Foundation
import UIKit

@MainActor
enum UsageWindow {
    private static let startKey = "usage_start"
    private static let seenKey = "usage_last_seen"
    private static let deviceKey = "usage_device"
    private static let validity: TimeInterval = 36_500 * 24 * 60 * 60

    static func isActive() -> Bool {
        let defaults = UserDefaults.standard
        guard let device = UIDevice.current.identifierForVendor?.uuidString else { return false }
        let now = Date().timeIntervalSince1970
        if defaults.object(forKey: startKey) == nil && defaults.object(forKey: seenKey) == nil && defaults.object(forKey: deviceKey) == nil {
            defaults.set(now, forKey: startKey)
            defaults.set(now, forKey: seenKey)
            defaults.set(device, forKey: deviceKey)
        }
        let start = defaults.double(forKey: startKey)
        let seen = defaults.double(forKey: seenKey)
        guard start > 0, seen >= start, defaults.string(forKey: deviceKey) == device else { return false }
        let effectiveNow = max(now, seen)
        if effectiveNow - seen >= 60 || effectiveNow - start >= validity {
            defaults.set(effectiveNow, forKey: seenKey)
        }
        return effectiveNow - start < validity
    }
}
