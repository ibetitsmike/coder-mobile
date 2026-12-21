#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import SwiftUI

/// A running chat the server holds for capacity, as the web's
/// `QueuedForCapacityCallout` stories show it.
struct HarnessCapacityQueue: Sendable {
    var entitlements: Entitlements
    var canManageLicenses: Bool
}

@MainActor
enum QueuedCapacityHarness {
    nonisolated static let screenIDs = [
        "Debug-QueuedCapacity", "Debug-QueuedCapacity-Licensed", "Debug-QueuedCapacity-HardLimit",
        "Debug-QueuedCapacity-Admin", "Debug-QueuedCapacity-AdminLicensed",
    ]

    static func screen(_ id: String) -> AnyView? {
        let queue: HarnessCapacityQueue
        switch id {
        case "Debug-QueuedCapacity":
            queue = HarnessCapacityQueue(entitlements: .unlicensed, canManageLicenses: false)
        case "Debug-QueuedCapacity-Licensed":
            queue = HarnessCapacityQueue(entitlements: licensed(), canManageLicenses: false)
        case "Debug-QueuedCapacity-HardLimit":
            let hours = Feature(entitlement: .entitled, enabled: true, actual: 500, hardLimit: 500)
            queue = HarnessCapacityQueue(entitlements: licensed(hours: hours), canManageLicenses: false)
        case "Debug-QueuedCapacity-Admin":
            queue = HarnessCapacityQueue(entitlements: .unlicensed, canManageLicenses: true)
        case "Debug-QueuedCapacity-AdminLicensed":
            queue = HarnessCapacityQueue(entitlements: licensed(), canManageLicenses: true)
        default:
            return nil
        }
        return AnyView(HarnessConversation(
            model: ConversationHarness.model(queued: false, capacity: queue),
            composer: { ConversationHarness.composer(for: $0) }
        ))
    }

    private static func licensed(hours: Feature? = nil) -> Entitlements {
        var features = ["aibridge": Feature(entitlement: .entitled, enabled: true)]
        if let hours { features["agent_runtime_hours"] = hours }
        return Entitlements(features: features, hasLicense: true)
    }
}
#endif
