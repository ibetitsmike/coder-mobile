import CoderNotifications
import Foundation
import Testing
import UserNotifications
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AlertContentTests {
    nonisolated static let secrets = ["Rotate keys", "Which vault?", "Vault A"]
    nonisolated static let alerts: [LocalAlert] = [
        LocalAlert(
            identifier: "question", kind: .question, title: "Rotate keys", body: "Which vault?",
            link: AlertLink.chat("c1"), playsSound: true,
            action: .answer(chatID: "c1", toolID: "q", choices: ["Vault A"])
        ),
        LocalAlert(
            identifier: "finished", kind: .finishedTurn, title: "Rotate keys", body: "Which vault?",
            link: AlertLink.chat("c1")
        ),
        LocalAlert(
            identifier: "failed", kind: .failedTurn, title: "Rotate keys", body: "Which vault?",
            link: AlertLink.chat("c1"), playsSound: true
        ),
        LocalAlert(
            identifier: "build", kind: .buildFailed, title: "Rotate keys", body: "Which vault?",
            link: AlertLink.workspace("w1"),
            action: .retryBuild(workspaceID: "w1", failedAt: Date(timeIntervalSince1970: 200))
        ),
        LocalAlert(
            identifier: "message", kind: .agentMessage, title: "Rotate keys", body: "Which vault?", link: nil
        ),
    ]

    private func everything(_ content: UNNotificationContent) -> String {
        var lines = [content.title, content.subtitle, content.body, content.threadIdentifier, content.categoryIdentifier]
        for value in content.userInfo.values {
            if let string = value as? String {
                lines.append(string)
            } else if let data = value as? Data {
                lines.append(String(decoding: data, as: UTF8.self))
            }
        }
        return lines.joined(separator: "\n")
    }

    @Test func lockedAlertsHoldOnlyTheirKind() {
        for alert in Self.alerts {
            let unlocked = AlertContent.make(alert, accountID: "a", locked: false)
            let content = AlertContent.make(alert, accountID: "a", locked: true)
            let body = switch alert.kind {
            case .question, .agentMessage: String(localized: "Needs you")
            case .finishedTurn: String(localized: "Finished")
            case .failedTurn, .buildFailed: String(localized: "Failed")
            }
            #expect(content.title == "Coder")
            #expect(content.body == body)
            let text = everything(content)
            for secret in Self.secrets { #expect(!text.contains(secret)) }
            #expect(content.categoryIdentifier.isEmpty)
            #expect(content.userInfo[LocalNotifications.accountKey] as? String == "a")
            #expect(content.userInfo[LocalNotifications.linkKey] as? String == alert.link?.absoluteString)
            #expect(content.threadIdentifier == unlocked.threadIdentifier)
            #expect(content.sound?.isEqual(unlocked.sound) ?? (unlocked.sound == nil))
        }
    }

    @Test func unlockedAlertsKeepTheirText() {
        for alert in Self.alerts {
            let content = AlertContent.make(alert, accountID: "a", locked: false)
            #expect(content.title == alert.title)
            #expect(content.body == alert.body)
            #expect(NotificationActions.action(of: content) == alert.action)
        }
    }

    @Test func aFailedButtonBringsNoTextBackUnderTheLock() throws {
        let note = NotificationActions.FailureNote(message: "Your answer was not sent", canRepeat: true)
        for (alert, body) in [(Self.alerts[0], String(localized: "Needs you")),
                          (Self.alerts[3], String(localized: "Failed"))] {
            let unlocked = AlertContent.make(alert, accountID: "a", locked: false)
            let content = try #require(AlertContent.afterFailure(unlocked, note, locked: true))
            let text = everything(content)
            for secret in Self.secrets + [note.message] { #expect(!text.contains(secret)) }
            #expect(content.body == body)
            #expect(content.categoryIdentifier.isEmpty)
            #expect(content.userInfo[LocalNotifications.linkKey] as? String == alert.link?.absoluteString)
        }
    }

    @Test func aFailedButtonSaysSoWithoutTheLock() throws {
        let note = NotificationActions.FailureNote(message: "Your answer was not sent", canRepeat: true)
        for alert in [Self.alerts[0], Self.alerts[3]] {
            let unlocked = AlertContent.make(alert, accountID: "a", locked: false)
            for canRepeat in [true, false] {
                let content = try #require(AlertContent.afterFailure(
                    unlocked, .init(message: note.message, canRepeat: canRepeat), locked: false
                ))
                #expect(content.subtitle == note.message)
                #expect(content.categoryIdentifier == (canRepeat ? unlocked.categoryIdentifier : ""))
            }
        }
    }

    @Test func theLockRemovesTheAlertsOfEveryAccount() {
        let contents = ["a", "b"].flatMap { accountID in
            [AlertContent.make(Self.alerts[0], accountID: accountID, locked: true),
             AlertContent.make(Self.alerts[0], accountID: accountID, locked: false)]
        }
        #expect(contents.filter(AlertContent.isHidden).map(\.threadIdentifier) == ["a.question", "b.question"])
        let coderWithSecrets = UNMutableNotificationContent()
        coderWithSecrets.title = "Coder"
        coderWithSecrets.body = "Which vault?"
        #expect(!AlertContent.isHidden(coderWithSecrets))
    }
}
