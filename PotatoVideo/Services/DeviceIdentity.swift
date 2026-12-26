import Foundation
import UIKit

// Read UIKit on the main actor and pass only value types to the network actor.
struct DeviceIdentity: Sendable {
    let deviceID: String
    let appID: String
    let platform: String
    let model: String
    let osVersion: String

    @MainActor static func current() -> DeviceIdentity? {
        let device = UIDevice.current
        guard let deviceID = device.identifierForVendor?.uuidString,
              let appID = Bundle.main.bundleIdentifier else { return nil }
        return DeviceIdentity(deviceID: deviceID, appID: appID,
                              platform: device.userInterfaceIdiom == .pad ? "ipad" : "ios",
                              model: device.model, osVersion: device.systemVersion)
    }
}
