#if DEBUG
import CoderAPI
import CoderDemo
import CoderModels
import CoderNotifications
import Foundation
import SettingsFeature
import SwiftUI
import os

/// The notification inbox on the demo deployment's notifications: the
/// Settings row and tab badge, the list, and its empty, failed and refused
/// states.
@MainActor
enum InboxHarness {
    nonisolated static let screenIDs = [
        "Debug-Settings-Inbox", "Debug-Inbox", "Debug-Inbox-Empty", "Debug-Inbox-Error", "Debug-Inbox-MarkError",
    ]
    nonisolated static let log = Logger(subsystem: "com.coder.ios", category: "InboxHarness")

    /// The demo's five notifications, three unread.
    static func demoService() -> InboxService {
        guard let server = try? DemoServer(pacing: .immediate) else {
            return InboxService(list: { _ in .init(notifications: []) }, setRead: { _, _ in throw CancellationError() }, markAllRead: {})
        }
        return .live(client: server.makeClient())
    }

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-Settings-Inbox":
            let inbox = InboxModel(service: demoService())
            return AnyView(HarnessSettings(inbox: inbox).task { await inbox.refresh() })
        case "Debug-Inbox":
            return AnyView(HarnessSettings(route: .inbox, inbox: InboxModel(service: demoService())))
        case "Debug-Inbox-Empty":
            let service = InboxService(list: { _ in .init(notifications: []) }, setRead: { _, _ in throw CancellationError() }, markAllRead: {})
            return AnyView(HarnessSettings(route: .inbox, inbox: InboxModel(service: service)))
        case "Debug-Inbox-Error":
            let service = InboxService(
                list: { _ in throw APIError.transport(code: -1009, description: "The Internet connection appears to be offline.") },
                setRead: { _, _ in throw CancellationError() },
                markAllRead: {}
            )
            return AnyView(HarnessSettings(route: .inbox, inbox: InboxModel(service: service)))
        case "Debug-Inbox-MarkError":
            // The first row's mark is refused: it shows read, then goes back
            // with the error above the list.
            var service = demoService()
            service.setRead = { _, _ in
                try await Task.sleep(for: .milliseconds(600))
                throw APIError.http(
                    status: 500,
                    response: APIErrorResponse(message: "Failed to update inbox notification read status.", detail: "database is locked"),
                    body: nil
                )
            }
            let inbox = InboxModel(service: service)
            return AnyView(HarnessSettings(route: .inbox, inbox: inbox).task {
                await inbox.refresh()
                guard let first = inbox.notifications?.first else { return }
                await inbox.setRead(first.id, isRead: true)
            })
        default:
            return nil
        }
    }
}
#endif
