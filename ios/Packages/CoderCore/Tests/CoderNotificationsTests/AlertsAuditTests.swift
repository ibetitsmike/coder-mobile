@testable import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import CoderNotifications

private struct Captured: Decodable { let body: [Chat] }

/// The chat as the server sends it now.
private func chat(_ status: ChatStatus, unread: Bool = false) throws -> Chat {
    var chat = try Fixture.decode(Captured.self, "chats-sidebar-default").body[0]
    chat.id = "c1"
    chat.ownerID = "me"
    chat.parentChatID = nil
    chat.archived = false
    chat.status = status
    chat.title = "Fix the flaky test"
    chat.titleSource = .generated
    chat.lastTurnSummary = nil
    chat.lastError = nil
    chat.hasUnread = unread
    chat.updatedAt = Timestamp(date: Date())
    return chat
}

private func statusEvent(_ chat: Chat) -> ChatWatchEvent {
    ChatWatchEvent(kind: .statusChange, chat: chat, toolCalls: nil, changedDiffStatus: nil)
}

/// The alert traces of the state machine audit (m7), each asserting the fixed outcome.
@MainActor
@Suite struct AlertsAuditTests {
    /// m7 7: a quiet snapshot served after the turn ended lands before the
    /// watch's status event.
    @Test func aQuietSnapshotBeforeTheWatchEventLeavesTheAlertToTheWatch() async throws {
        let alerts = Alerts()
        let notifier = alerts.notifier()
        notifier.receive(statusEvent(try chat(.running)))
        notifier.receiveSnapshot([try chat(.waiting, unread: true)], announce: false)
        notifier.receive(statusEvent(try chat(.waiting, unread: true)))
        await notifier.settle()
        #expect(alerts.posted.map(\.identifier) == ["chat.c1"])
    }

    /// m7 8: the process dies before the delayed memory write.
    @Test func aKillBeforeTheDelayedWriteDoesNotAnnounceTheTurnAgain() async throws {
        let alerts = Alerts()
        do {
            let notifier = alerts.notifier(saveDelay: .seconds(60))
            notifier.receiveSnapshot([try chat(.running)], announce: false)
            notifier.receive(statusEvent(try chat(.running)))
            notifier.receive(statusEvent(try chat(.waiting, unread: true)))
            for _ in 0..<200 where alerts.posted.isEmpty {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(alerts.posted.map(\.identifier) == ["chat.c1"])
        }
        // No settle and no flush: iOS relaunches the process for a refresh.
        let relaunched = alerts.notifier()
        relaunched.receiveSnapshot([try chat(.waiting, unread: true)], announce: true)
        await relaunched.settle()
        #expect(alerts.posted.map(\.identifier) == ["chat.c1"])
    }
}

@MainActor
final class Alerts {
    var posted: [LocalAlert] = []
    let defaults = UserDefaults(suiteName: UUID().uuidString)!

    func notifier(labelWait: Duration = .zero, saveDelay: Duration = .zero) -> Notifier {
        Notifier(
            userID: "me",
            scope: "coder.example.com.me",
            dependencies: .init(
                settings: { NotificationSettings(questions: false, finishedTurns: true) },
                isOnScreen: { _ in false },
                pendingInput: { _ in nil },
                post: { [unowned self] in posted.append($0) }
            ),
            defaults: defaults,
            labelWait: labelWait,
            saveDelay: saveDelay
        )
    }
}
