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

private func processDefaults() -> UserDefaults {
    UserDefaults(suiteName: UUID().uuidString)!
}

/// The push registration and alert traces of the state machine audit (m7),
/// each asserting the fixed outcome.
@MainActor
@Suite struct PushAlertsAuditTests {
    /// m7 1: a failed DELETE in `unregister()` is not recorded as done.
    @Test func aFailedUnregisterIsSentAgain() async {
        let server = RowServer()
        let a = Launch(server: server, defaults: processDefaults())
        await a.sync()
        await a.receiveToken()
        #expect(server.hasRow && a.registration.isActive)

        server.fail("DELETE")
        await a.registration.unregister()
        server.fail("DELETE", false)
        await a.sync()
        await a.registration.unregister()

        #expect(server.requests == ["POST", "DELETE", "DELETE"])
        #expect(!server.hasRow)
        #expect(!a.registration.isActive)
    }

    /// m7 4: a launch that never registers (permission turned off in iOS
    /// Settings), then a sign-out.
    @Test func aLaunchThatNeverRegistersRemovesTheEarlierLaunchesRow() async {
        let server = RowServer()
        let defaults = processDefaults()
        let first = Launch(server: server, defaults: defaults)
        await first.sync()
        await first.receiveToken()
        #expect(server.hasRow)

        let next = Launch(server: server, defaults: defaults)
        next.authorized = false
        await next.sync()
        await next.registration.unregister()
        #expect(server.requests == ["POST", "DELETE"])
        #expect(!server.hasRow)
    }

    /// m7 4: every chat kind turned off while offline, then a relaunch.
    @Test func chatsTurnedOffOfflineAreDeletedAfterARelaunch() async {
        let server = RowServer()
        let defaults = processDefaults()
        let first = Launch(server: server, defaults: defaults)
        await first.sync()
        await first.receiveToken()
        first.settings = NotificationSettings()
        server.fail("DELETE")
        await first.sync()
        #expect(server.hasRow)
        server.fail("DELETE", false)

        let next = Launch(server: server, defaults: defaults)
        next.settings = NotificationSettings()
        await next.sync()
        await next.sync()
        #expect(server.requests == ["POST", "DELETE", "DELETE"])
        #expect(!server.hasRow)
    }

    /// m7 5: the registration the last launch confirmed still counts in a
    /// background relaunch, so its refresh leaves the turn to the push.
    @Test func aBackgroundRelaunchLeavesThePushedTurnToTheServer() async throws {
        let server = RowServer()
        let defaults = processDefaults()
        let alerts = Alerts()
        let first = Launch(server: server, defaults: defaults)
        await first.sync()
        await first.receiveToken()
        alerts.push = first
        let live = alerts.notifier()
        live.receiveSnapshot([try chat(.running)], announce: false)
        await live.settle()
        #expect(first.registration.isActive)

        // The turn ends while the process is suspended: the server pushes it.
        #expect(server.hasRow)
        // iOS kills the process, then relaunches it for BGAppRefreshTask.
        let relaunched = Launch(server: server, defaults: defaults)
        alerts.push = relaunched
        let bg = alerts.notifier()
        bg.receiveSnapshot([try chat(.waiting, unread: true)], announce: true)
        await bg.settle()
        #expect(alerts.posted.isEmpty)
    }

    /// m7 6: the turn ended before the 204, so the server pushed nothing.
    @Test func registrationConfirmedDuringTheLabelWaitKeepsTheLocalAlert() async throws {
        let server = RowServer()
        let launch = Launch(server: server, defaults: processDefaults())
        let alerts = Alerts()
        alerts.push = launch
        let notifier = alerts.notifier(labelWait: .seconds(60))
        notifier.receive(statusEvent(try chat(.running)))
        notifier.receive(statusEvent(try chat(.waiting, unread: true)))
        await launch.sync()
        await launch.receiveToken()
        #expect(launch.registration.isActive)
        await notifier.settle()
        #expect(alerts.posted.map(\.identifier) == ["chat.c1"])
    }

    /// m7 6: the server pushed the turn before a later request failed.
    @Test func aFailureDuringTheLabelWaitAddsNoAlertToThePush() async throws {
        let server = RowServer()
        let launch = Launch(server: server, defaults: processDefaults())
        await launch.sync()
        await launch.receiveToken()
        let alerts = Alerts()
        alerts.push = launch
        let notifier = alerts.notifier(labelWait: .seconds(60))
        notifier.receive(statusEvent(try chat(.running)))
        notifier.receive(statusEvent(try chat(.waiting, unread: true)))
        // A toggle's POST fails offline.
        server.fail("POST")
        launch.settings.questions = true
        await launch.sync()
        #expect(!launch.registration.isActive)
        await notifier.settle()
        #expect(alerts.posted.isEmpty)
    }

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
