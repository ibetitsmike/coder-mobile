import CoderModels
import CoderRealtime
import Foundation

/// The one inbox watch of a session (`read_status=unread`, every
/// template), shared by the inbox and the local alerts. The alerts see only
/// what their own watch used to: the build failure and agent message
/// templates, while one of their toggles is on.
@MainActor
public final class InboxFeed {
    private let inbox: InboxModel
    private let notifier: Notifier?
    private let alertsOn: @MainActor () -> Bool
    private var hasOpened = false

    /// `notifier` is nil where nothing may post an alert (the demo).
    public init(inbox: InboxModel, notifier: Notifier?, alertsOn: @escaping @MainActor () -> Bool) {
        self.inbox = inbox
        self.notifier = notifier
        self.alertsOn = alertsOn
    }

    /// Follows the socket until it stops for good. A reconnect, after a
    /// network drop or a return from the background, reads the newest page
    /// for what arrived while the socket was down.
    public func run(_ events: AsyncStream<RealtimeEvent>) async {
        for await event in events {
            switch event {
            case .open:
                if hasOpened { await inbox.refresh() }
                hasOpened = true
            case .frame(let frame):
                receive(frame.data)
            case .unauthorized, .closed:
                return
            case .disconnected:
                continue
            }
        }
    }

    func receive(_ data: Data) {
        guard let response = try? WireJSON.decoder.decode(GetInboxNotificationResponse.self, from: data) else { return }
        inbox.receive(response)
        if let notifier, alertsOn(), Notifier.inboxTemplates.contains(response.notification.templateID) {
            notifier.receiveInboxFrame(response.notification)
        }
    }
}
