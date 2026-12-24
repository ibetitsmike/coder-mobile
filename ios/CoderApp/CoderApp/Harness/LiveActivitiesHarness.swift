#if DEBUG
import ActivityKit
import SwiftUI

/// Live Activities as the Lock Screen and the Dynamic Island show them.
/// Leave the app to see them. Stop does nothing, as no account is signed in.
@MainActor
enum LiveActivitiesHarness {
    typealias State = AgentActivityAttributes.ContentState
    static let screenIDs = ["Debug-LiveActivities", "Debug-LiveActivities-Unsure", "Debug-LiveActivities-Ended"]

    static func screen(_ id: String) -> AnyView {
        AnyView(Text(verbatim: "Go to the Home Screen or lock the device").task { await show(states(id)) })
    }

    private static func states(_ id: String) -> [State] {
        let now = Date.now
        let title = "Fix the flaky workspace build test on Windows runners"
        let long = now.addingTimeInterval(-3725)
        return switch id {
        case "Debug-LiveActivities-Unsure": [
            State(title: title, phase: .working, since: long, checkedAt: now.addingTimeInterval(-600)),
            State(title: title, phase: .working, since: long, checkedAt: now, stopFailed: true),
            State(title: nil, phase: .working, since: long, checkedAt: now),
        ]
        case "Debug-LiveActivities-Ended": [
            State(title: title, phase: .failed, since: now, checkedAt: now),
            State(title: "Update the docs", phase: .finished, since: now, checkedAt: now),
            State(title: "Update the docs", phase: .stopping, since: now, checkedAt: now),
        ]
        default: [
            State(title: title, phase: .working, since: now.addingTimeInterval(-83), checkedAt: now),
            State(title: "Pick a database", phase: .needsYou, since: now, checkedAt: now),
        ]
        }
    }

    private static func show(_ states: [State]) async {
        let system = AgentActivities.System.live
        for item in system.items() { await system.end(item.id, item.state, nil) }
        for (index, state) in states.enumerated() {
            let attributes = AgentActivityAttributes(chatID: "harness-\(index)", accountID: "harness", host: "coder.example.com")
            // One that is already stale does not start.
            let stale = max(state.checkedAt.addingTimeInterval(AgentActivities.freshness), .now.addingTimeInterval(1))
            _ = try? system.start(attributes, state, stale)
        }
    }
}
#endif
