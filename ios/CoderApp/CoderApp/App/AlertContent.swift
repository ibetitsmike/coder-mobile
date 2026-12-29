import CoderNotifications
import Foundation
import UserNotifications

/// What a notification holds. With the app lock on it is the app's name and
/// the kind, and nothing of the chat, not even in fields that iOS does not show.
@MainActor
enum AlertContent {
    static func make(_ alert: LocalAlert, accountID: String, locked: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = accountID + "." + alert.identifier
        content.userInfo[LocalNotifications.accountKey] = accountID
        if let link = alert.link { content.userInfo[LocalNotifications.linkKey] = link.absoluteString }
        if alert.playsSound {
            content.sound = UNNotificationSound(named: UNNotificationSoundName("chime.caf"))
        }
        // The app lock covers what a chat asks and changes to a workspace.
        if locked {
            content.title = "Coder"
            content.body = hiddenText(alert.kind)
        } else {
            content.title = alert.title
            content.body = alert.body
            NotificationActions.set(alert.action, on: content)
        }
        return content
    }

    static func afterFailure(
        _ content: UNNotificationContent, _ note: NotificationActions.FailureNote, locked: Bool
    ) -> UNMutableNotificationContent? {
        if locked {
            let hidden = UNMutableNotificationContent()
            hidden.title = "Coder"
            if case .retryBuild? = NotificationActions.action(of: content) {
                hidden.body = String(localized: "Failed")
            } else {
                hidden.body = String(localized: "Needs you")
            }
            hidden.threadIdentifier = content.threadIdentifier
            for key in [LocalNotifications.accountKey, LocalNotifications.linkKey] {
                if let value = content.userInfo[key] { hidden.userInfo[key] = value }
            }
            hidden.sound = .default
            return hidden
        }
        guard let mutable = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        mutable.subtitle = note.message
        mutable.sound = .default
        if !note.canRepeat { NotificationActions.set(nil, on: mutable) }
        return mutable
    }

    static func isHidden(_ content: UNNotificationContent) -> Bool {
        content.title == "Coder" && content.subtitle.isEmpty && content.categoryIdentifier.isEmpty
            && NotificationActions.action(of: content) == nil
            && [String(localized: "Needs you"), String(localized: "Finished"), String(localized: "Failed")].contains(content.body)
    }

    private static func hiddenText(_ kind: LocalAlert.Kind) -> String {
        switch kind {
        case .question, .agentMessage: String(localized: "Needs you")
        case .finishedTurn: String(localized: "Finished")
        case .failedTurn, .buildFailed: String(localized: "Failed")
        }
    }
}
