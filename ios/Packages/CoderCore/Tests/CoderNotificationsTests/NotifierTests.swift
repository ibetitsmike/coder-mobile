import CoderAPI
@testable import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import Synchronization
import Testing
@testable import CoderNotifications

private struct Captured: Decodable { let body: [Chat] }

private func chat(_ status: ChatStatus, id: String = "c1", _ overrides: (inout Chat) -> Void = { _ in }) throws -> Chat {
    var chat = try Fixture.decode(Captured.self, "chats-sidebar-default").body[0]
    chat.id = id
    chat.ownerID = "me"
    chat.parentChatID = nil
    chat.archived = false
    chat.status = status
    chat.title = "Fix the flaky test"
    chat.lastTurnSummary = nil
    chat.lastError = nil
    chat.hasUnread = false
    overrides(&chat)
    return chat
}

private func stamp(_ seconds: TimeInterval) -> Timestamp { Timestamp(date: Date(timeIntervalSince1970: seconds)) }

private func event(_ kind: ChatWatchEventKind, _ chat: Chat) -> ChatWatchEvent {
    ChatWatchEvent(kind: kind, chat: chat, toolCalls: nil, changedDiffStatus: nil)
}

@Suite struct ChatAlertRulesTests {
    @Test func liveFollowsTheChimeForFinishedTurnsAndAnyChangeToError() throws {
        func outcome(_ from: ChatStatus?, _ to: ChatStatus, _ overrides: (inout Chat) -> Void = { _ in }) throws -> TurnOutcome? {
            ChatAlertRules.liveOutcome(previous: from, chat: try chat(to, overrides), userID: "me")
        }
        #expect(try outcome(.running, .waiting) == .finished)
        #expect(try outcome(.running, .paused) == .finished)
        #expect(try outcome(.interrupting, .paused) == nil)
        #expect(try outcome(.waiting, .error) == .failed)
        #expect(try outcome(.error, .error) == nil)
        #expect(try outcome(nil, .waiting) == nil)
        #expect(try outcome(.running, .waiting) { $0.parentChatID = "root" } == nil)
        #expect(try outcome(.running, .waiting) { $0.ownerID = "someone" } == nil)
    }

    @Test func aSnapshotNeedsAnUnreadAnswerThatWasNotThereBefore() throws {
        func outcome(_ previous: SeenChat?, _ to: ChatStatus, unread: Bool = true, created: TimeInterval = 100) throws -> TurnOutcome? {
            let current = try chat(to) {
                $0.hasUnread = unread
                $0.createdAt = stamp(created)
            }
            return ChatAlertRules.snapshotOutcome(previous: previous, chat: current, userID: "me", since: stamp(500))
        }
        #expect(try outcome(SeenChat(status: .running, hasUnread: false, lastTurnSummary: nil), .waiting) == .finished)
        #expect(try outcome(SeenChat(status: .waiting, hasUnread: false, lastTurnSummary: nil), .error) == .failed)
        #expect(try outcome(SeenChat(status: .waiting, hasUnread: true, lastTurnSummary: nil), .waiting) == nil)
        #expect(try outcome(SeenChat(status: .running, hasUnread: false, lastTurnSummary: nil), .waiting, unread: false) == nil)
        #expect(try outcome(SeenChat(status: .waiting, hasUnread: false, lastTurnSummary: nil), .running) == nil)
        #expect(try outcome(nil, .waiting, created: 600) == .finished)
        #expect(try outcome(nil, .waiting, created: 400) == nil)
    }

    @Test func theBodyIsTheNewLabelOrTheErrorElseTheServersFallback() throws {
        let labelled = try chat(.waiting) { $0.lastTurnSummary = "Fixed the race in runner.go" }
        #expect(ChatAlertRules.body(for: .finished, chat: labelled, previousSummary: nil) == "Fixed the race in runner.go")
        #expect(ChatAlertRules.body(for: .finished, chat: labelled, previousSummary: "Fixed the race in runner.go") == "Finished latest turn")
        let failed = try chat(.error) { $0.lastError = ChatError(message: "Rate limited", retryable: true) }
        #expect(ChatAlertRules.body(for: .failed, chat: failed, previousSummary: nil) == "Rate limited")
        #expect(ChatAlertRules.body(for: .failed, chat: try chat(.error), previousSummary: nil) == "Hit an error")
    }
}

@MainActor
private final class Harness {
    var settings = NotificationSettings(questions: true, finishedTurns: true, buildFailures: true)
    var onScreen: Set<String> = []
    var questions: [String: String] = [:]
    var posted: [LocalAlert] = []
    var chimes = 0
    var pushActive = false
    let defaults = CountingDefaults(suiteName: UUID().uuidString)!
    nonisolated static let memoryKey = "notifications.coder.example.com.me.memory"

    func notifier(labelWait: Duration = .zero, saveDelay: Duration = .zero) -> Notifier {
        let questions = questions
        return Notifier(
            userID: "me",
            scope: "coder.example.com.me",
            dependencies: .init(
                settings: { [unowned self] in settings },
                isOnScreen: { [unowned self] in onScreen.contains($0) },
                pendingInput: { questions[$0.id].map { PendingAlert(body: $0) } },
                post: { [unowned self] in posted.append($0) },
                chime: { [unowned self] in chimes += 1 },
                pushActive: { [unowned self] _ in pushActive }
            ),
            defaults: defaults,
            labelWait: labelWait,
            saveDelay: saveDelay
        )
    }
}

/// Counts the notifier's memory writes.
private final class CountingDefaults: UserDefaults {
    var memoryWrites = 0

    override func set(_ value: Any?, forKey key: String) {
        if key == Harness.memoryKey { memoryWrites += 1 }
        super.set(value, forKey: key)
    }
}

@MainActor
@Suite struct NotifierTests {
    @Test func aFinishedTurnWaitsForItsLabel() async throws {
        let harness = Harness()
        let notifier = harness.notifier(labelWait: .seconds(60))
        notifier.receive(event(.statusChange, try chat(.running) { $0.lastTurnSummary = "Old label" }))
        notifier.receive(event(.statusChange, try chat(.waiting) { $0.lastTurnSummary = "Old label" }))
        #expect(harness.posted.isEmpty)
        notifier.receive(event(.summaryChange, try chat(.waiting) { $0.lastTurnSummary = "Fixed the race" }))
        await notifier.settle()
        #expect(harness.posted == [LocalAlert(
            identifier: "chat.c1", kind: .finishedTurn, title: "Fix the flaky test", body: "Fixed the race",
            link: URL(string: "coder-ios://chat/c1")!
        )])
    }

    @Test func anAlertTakesTheGeneratedTitleThatArrivesAfterTheLabel() async throws {
        let harness = Harness()
        let notifier = harness.notifier(labelWait: .seconds(60))
        func prompt(_ chat: inout Chat) {
            chat.title = "Reply with exactly: notify test one"
            chat.titleSource = .fallback
            chat.titleUpdatedAt = stamp(100)
        }
        notifier.receive(event(.statusChange, try chat(.running, prompt)))
        notifier.receive(event(.statusChange, try chat(.waiting, prompt)))
        notifier.receive(event(.summaryChange, try chat(.waiting) {
            prompt(&$0)
            $0.lastTurnSummary = "Replied with requested text"
        }))
        notifier.receive(event(.titleChange, try chat(.waiting) {
            $0.title = "Notify test one"
            $0.titleSource = .generated
            $0.titleUpdatedAt = stamp(200)
        }))
        await notifier.settle()
        #expect(harness.posted.map { "\($0.title) / \($0.body)" } == ["Notify test one / Replied with requested text"])
    }

    @Test func settlingPostsWithTheFallbackAndAQuestionUsesItsText() async throws {
        let harness = Harness()
        harness.questions = ["c2": "Which database?"]
        let notifier = harness.notifier(labelWait: .seconds(60))
        for id in ["c1", "c2"] {
            notifier.receive(event(.statusChange, try chat(.running, id: id)))
            notifier.receive(event(.statusChange, try chat(.waiting, id: id)))
        }
        await notifier.settle()
        #expect(Set(harness.posted.map { "\($0.identifier) \($0.kind) \($0.body)" }) == [
            "chat.c1 finishedTurn Finished latest turn",
            "chat.c2 question Which database?",
        ])
    }

    @Test func theOpenChatAndTurnedOffKindsStayQuiet() async throws {
        let harness = Harness()
        harness.onScreen = ["c1"]
        harness.settings = NotificationSettings(questions: true)
        let notifier = harness.notifier()
        for id in ["c1", "c2"] {
            notifier.receive(event(.statusChange, try chat(.running, id: id)))
            notifier.receive(event(.statusChange, try chat(.waiting, id: id)))
        }
        notifier.receive(event(.statusChange, try chat(.error, id: "c3")))
        await notifier.settle()
        #expect(harness.posted.isEmpty)
    }

    @Test func theCompletionSoundAloneChimesForFinishedTurnsRightAway() async throws {
        let harness = Harness()
        harness.settings = NotificationSettings(completionSound: true)
        let notifier = harness.notifier(labelWait: .seconds(60))
        notifier.receive(event(.statusChange, try chat(.running)))
        notifier.receive(event(.statusChange, try chat(.waiting)))
        notifier.receive(event(.statusChange, try chat(.error, id: "c2")))
        await notifier.settle()
        #expect(harness.chimes == 1)
        #expect(harness.posted.isEmpty)
    }

    @Test func aBurstOfWatchEventsWritesTheMemoryOnce() async throws {
        let harness = Harness()
        let notifier = harness.notifier(saveDelay: .milliseconds(50))
        // No turn ends in it: an alert's memory is written at once.
        for status in [ChatStatus.running, .requiresAction, .running] {
            notifier.receive(event(.statusChange, try chat(status)))
        }
        #expect(harness.defaults.memoryWrites == 0)
        for _ in 0..<200 where harness.defaults.memoryWrites == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.defaults.memoryWrites == 1)
        #expect(harness.defaults.data(forKey: Harness.memoryKey) != nil)
    }

    @Test func settleWritesAWaitingMemoryChange() async throws {
        let harness = Harness()
        let notifier = harness.notifier(saveDelay: .seconds(60))
        notifier.receive(event(.statusChange, try chat(.running)))
        #expect(harness.defaults.memoryWrites == 0)
        await notifier.settle()
        #expect(harness.defaults.memoryWrites == 1)
        notifier.flush()
        #expect(harness.defaults.memoryWrites == 1)
    }

    @Test func aBackgroundSnapshotComparesWithWhatTheLastRunSaw() async throws {
        let harness = Harness()
        let first = harness.notifier()
        first.receiveSnapshot([try chat(.running, id: "c1") { $0.updatedAt = stamp(400) }, try chat(.waiting, id: "c2") { $0.updatedAt = stamp(500) }], announce: false)
        await first.settle()
        #expect(harness.posted.isEmpty)

        let next = harness.notifier()
        next.receiveSnapshot([
            try chat(.error, id: "c1") {
                $0.hasUnread = true
                $0.lastError = ChatError(message: "Rate limited", retryable: true)
            },
            try chat(.waiting, id: "c2"),
            try chat(.waiting, id: "c3") {
                $0.hasUnread = true
                $0.createdAt = stamp(600)
            },
        ], announce: true)
        await next.settle()
        #expect(Set(harness.posted.map { "\($0.identifier) \($0.kind) \($0.body)" }) == [
            "chat.c1 failedTurn Rate limited",
            "chat.c3 finishedTurn Finished latest turn",
        ])
    }

    @Test func serverPushPostsNoChatAlertsLiveOrOnRefreshAndRemembersTheChats() async throws {
        let harness = Harness()
        harness.pushActive = true
        harness.settings.completionSound = true
        harness.questions = ["c2": "Which database?"]
        let notifier = harness.notifier()
        for id in ["c1", "c2"] {
            notifier.receive(event(.statusChange, try chat(.running, id: id)))
            notifier.receive(event(.statusChange, try chat(.waiting, id: id)))
        }
        notifier.receive(event(.statusChange, try chat(.error, id: "c3")))
        notifier.receiveSnapshot([try chat(.waiting, id: "c4") {
            $0.hasUnread = true
            $0.createdAt = stamp(600)
        }], announce: true)
        await notifier.settle()
        #expect(harness.posted.isEmpty)
        #expect(harness.chimes == 0, "the pushes carry the sound")

        // Turning push off does not replay what the notifier already saw.
        harness.pushActive = false
        notifier.receiveSnapshot([try chat(.waiting, id: "c4") { $0.hasUnread = true }], announce: true)
        await notifier.settle()
        #expect(harness.posted.isEmpty)
    }

    @Test func serverPushKeepsTheChimeForTurnsItDoesNotPush() async throws {
        let harness = Harness()
        harness.pushActive = true
        harness.settings = NotificationSettings(buildFailures: true, completionSound: true)
        let notifier = harness.notifier()
        notifier.receive(event(.statusChange, try chat(.running)))
        notifier.receive(event(.statusChange, try chat(.waiting)))
        await notifier.settle()
        #expect(harness.chimes == 1)
        #expect(harness.posted.isEmpty)
    }

    @Test func serverPushLeavesInboxAlertsLocal() throws {
        let harness = Harness()
        harness.pushActive = true
        let notifier = harness.notifier()
        let failure = InboxNotification(
            id: "n1", templateID: Notifier.buildFailureTemplates[0], targets: ["ws-1"],
            title: "Build failed", content: "It failed.", readAt: nil, createdAt: stamp(100)
        )
        notifier.receiveInboxFrame(failure)
        #expect(harness.posted.map(\.kind) == [.buildFailed])
    }
}

@MainActor
@Suite struct InboxAlertTests {
    func notification(_ id: String, template: String = Notifier.buildFailureTemplates[0], created: TimeInterval, read: Bool = false) -> InboxNotification {
        InboxNotification(
            id: id, templateID: template, targets: ["ws-\(id)", "me"],
            title: "Workspace \"dev\" automatic build failed", content: "The workspace failed to start.",
            readAt: read ? stamp(created) : nil, createdAt: stamp(created)
        )
    }

    @Test func backgroundQuestionsCommitOnlyAfterResolutionAndDoNotReplay() throws {
        let harness = Harness()
        harness.settings = NotificationSettings(questions: true, finishedTurns: true)
        let notifier = harness.notifier()
        let waiting = try chat(.waiting) { $0.hasUnread = true; $0.createdAt = stamp(100) }
        notifier.receiveSnapshot([], announce: true, readAt: stamp(50))
        #expect(notifier.questionCandidates(in: [waiting]).count == 1)
        notifier.receiveSnapshot([waiting], announce: true, questions: [:], deferred: [waiting.id])
        #expect(harness.posted.isEmpty)
        let resumed = harness.notifier()
        #expect(resumed.questionCandidates(in: [waiting]).count == 1)
        resumed.receiveSnapshot([waiting], announce: true, questions: [waiting.id: PendingAlert(body: "Approve?")])
        resumed.receive(event(.statusChange, waiting))
        let next = harness.notifier()
        #expect(next.questionCandidates(in: [waiting]).isEmpty)
        next.receiveSnapshot([waiting], announce: true, questions: [:])
        #expect(harness.posted.map(\.kind) == [.question])
        #expect(harness.posted.first?.body == "Approve?")
    }

    @Test func inboxPagesAndFramesDeduplicateByIDAcrossRelaunch() {
        let harness = Harness()
        harness.settings = NotificationSettings(buildFailures: true)
        let notifier = harness.notifier()
        notifier.receiveInboxPage([], readAt: stamp(100))
        let a = notification("a", created: 200), b = notification("b", created: 200)
        notifier.receiveInboxFrame(a)
        notifier.receiveInboxPage([a, b], readAt: stamp(201))
        harness.notifier().receiveInboxFrame(b)
        #expect(harness.posted.map(\.identifier) == ["inbox.a", "inbox.b"])
        notifier.settingsChanged(from: harness.settings, to: NotificationSettings())
        notifier.receiveInboxPage([notification("old", created: 300)], readAt: stamp(301))
        #expect(harness.posted.count == 2)
    }

    @Test func switchingAwayDoesNotReplayTheLastPushedTurn() throws {
        let harness = Harness()
        harness.settings = NotificationSettings(finishedTurns: true)
        let schedule = NotificationSchedule(scope: "coder.example.com.me", defaults: harness.defaults)
        _ = schedule.deliveryID()
        harness.notifier().receiveSnapshot([try chat(.running)], announce: false)
        schedule.endedPush(start: stamp(100).date, end: stamp(200).date)
        let waiting = try chat(.waiting) { $0.hasUnread = true; $0.updatedAt = stamp(150) }
        harness.notifier().receiveSnapshot([waiting], announce: true, questions: [:])
        #expect(harness.posted.isEmpty)
        schedule.remove()
        #expect(!schedule.wasPushed(at: stamp(150).date))
    }

    @Test func stoppedNotifierCannotRecreatePurgedMemory() throws {
        let harness = Harness()
        let notifier = harness.notifier()
        notifier.receive(event(.statusChange, try chat(.running)))
        notifier.stop()
        harness.defaults.removeObject(forKey: Harness.memoryKey)
        notifier.receiveSnapshot([try chat(.error)], announce: true)
        notifier.receiveInboxFrame(notification("a", created: 200))
        #expect(harness.defaults.data(forKey: Harness.memoryKey) == nil)
        #expect(harness.posted.isEmpty)
    }

    @Test func postsNewUnreadBuildFailuresAfterTheFirstPage() throws {
        let harness = Harness()
        harness.settings = NotificationSettings(buildFailures: true)
        let notifier = harness.notifier()
        notifier.receiveInboxPage([notification("old", created: 100)], readAt: stamp(150))
        #expect(harness.posted.isEmpty)
        notifier.receiveInboxPage([
            notification("new", created: 200),
            notification("read", created: 300, read: true),
            notification("other", template: "00000000-0000-0000-0000-000000000000", created: 400),
            notification("old", created: 100),
        ], readAt: stamp(500))
        #expect(harness.posted == [LocalAlert(
            identifier: "inbox.new", kind: .buildFailed, title: "Workspace \"dev\" automatic build failed",
            body: "The workspace failed to start.", link: URL(string: "coder-ios://workspace/ws-new")!,
            action: .retryBuild(workspaceID: "ws-new", failedAt: Date(timeIntervalSince1970: 200))
        )])
        notifier.receiveInboxPage([notification("new", created: 200)], readAt: stamp(600))
        #expect(harness.posted.count == 1)
    }

    @Test func anEmptyFirstPageStillLetsTheFirstFailureThrough() throws {
        let harness = Harness()
        harness.settings = NotificationSettings(buildFailures: true)
        let notifier = harness.notifier()
        notifier.receiveInboxPage([], readAt: stamp(100))
        notifier.receiveInboxFrame(notification("first", created: 90))
        #expect(harness.posted.map(\.identifier) == ["inbox.first"])
        notifier.receiveInboxPage([notification("first", created: 90), notification("second", created: 120)], readAt: stamp(200))
        #expect(harness.posted.map(\.identifier) == ["inbox.first", "inbox.second"])
    }

    @Test func anAgentsMessageFollowsTheQuestionToggleAndOpensTheApp() throws {
        let harness = Harness()
        harness.settings = NotificationSettings(questions: true)
        let notifier = harness.notifier()
        var message = notification("ask", template: Notifier.agentMessageTemplate, created: 100)
        message.targets = []
        notifier.receiveInboxFrame(message)
        notifier.receiveInboxFrame(notification("build", created: 110))
        #expect(harness.posted == [LocalAlert(
            identifier: "inbox.ask", kind: .agentMessage, title: "Workspace \"dev\" automatic build failed",
            body: "The workspace failed to start.", link: nil
        )])
        harness.settings = NotificationSettings(buildFailures: true)
        notifier.receiveInboxFrame(notification("ask2", template: Notifier.agentMessageTemplate, created: 120))
        #expect(harness.posted.count == 1)
    }

    @Test func inboxTimesWithAnOffsetCompareAsInstants() throws {
        let local = try #require(Timestamp(rfc3339: "2026-11-21T10:00:00+01:00"))
        let utc = try #require(Timestamp(rfc3339: "2026-11-21T09:30:00Z"))
        #expect(local < utc)
    }

    @Test func aFramesMarkdownBecomesPlainTextWithoutCodeBackticks() {
        let harness = Harness()
        harness.settings = NotificationSettings(questions: true)
        let notifier = harness.notifier()
        var message = notification("ask", template: Notifier.agentMessageTemplate, created: 100)
        message.title = "Deploy **landed**"
        message.content = "Deploy **landed**: build `abc123` is live"
        notifier.receiveInboxFrame(message)
        #expect(harness.posted.map { "\($0.title) / \($0.body)" } == ["Deploy landed / Deploy landed: build abc123 is live"])
    }

    @Test func aPagesMarkdownBecomesPlainText() {
        // Captured on a development deployment.
        let content = "Automatic build of your workspace **m11-autobuild-fail** failed.\n\nThe specified reason was \"**autostart**\"."
        #expect(Notifier.plainText(fromMarkdown: content) == "Automatic build of your workspace m11-autobuild-fail failed.\n\nThe specified reason was \"autostart\".")
    }
}

@Suite struct NotificationSettingsTests {
    @Test func eachAccountKeepsItsOwnChoices() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let first = NotificationSettings.scope(deployment: "coder.example.com", userID: "u1")
        let second = NotificationSettings.scope(deployment: "dev.example.com", userID: "u1")
        NotificationSettings(questions: true, completionSound: true).save(to: defaults, scope: first)
        #expect(NotificationSettings.load(from: defaults, scope: first) == NotificationSettings(questions: true, completionSound: true))
        #expect(NotificationSettings.load(from: defaults, scope: second) == NotificationSettings())
    }
}

/// Plays one scripted connection per `connect` and records each request.
/// When the script runs out the socket stays open and silent.
private final class InboxSocketScript: WebSocketConnecting, Sendable {
    enum Connection {
        case frames([String], thenDrop: Bool)
        case reject(status: Int)
    }

    private let state: Mutex<(script: [Connection], requests: [URLRequest])>

    init(_ script: [Connection]) {
        state = Mutex((script, []))
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        let next = state.withLock { state -> Connection? in
            state.requests.append(request)
            return state.script.isEmpty ? nil : state.script.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            switch next {
            case .frames(let frames, let drops):
                continuation.yield(.open)
                for frame in frames { continuation.yield(.frame(.text(frame))) }
                // 1006: the connection went away, as when iOS suspends
                // the app or the network drops.
                if drops { continuation.finish(throwing: SocketClosed(closeCode: 1006)) }
            case .reject(let status):
                continuation.finish(throwing: SocketClosed(httpStatus: status))
            case nil:
                continuation.yield(.open)
            }
        }
    }
}

private actor FixedToken: CredentialProvider {
    func accessToken() async throws -> String { "token" }
    func refreshedToken(after failedToken: String) async throws -> String { throw CancellationError() }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct InboxFeedTests {
    let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken())

    nonisolated static func row(_ id: String, template: String, created: TimeInterval) -> InboxNotification {
        InboxNotification(
            id: id, templateID: template, targets: ["ws-\(id)"], title: "Title \(id)", content: "Body \(id)",
            readAt: nil, createdAt: stamp(created)
        )
    }

    func frame(_ id: String, template: String, created: TimeInterval, unread: Int) throws -> String {
        let response = GetInboxNotificationResponse(notification: Self.row(id, template: template, created: created), unreadCount: unread)
        return String(decoding: try WireJSON.encoder.encode(response), as: UTF8.self)
    }

    private func socket(_ script: InboxSocketScript) -> ReconnectingSocket {
        ReconnectingSocket(
            client: client,
            request: API.watchInboxNotifications(readStatus: "unread", format: "markdown"),
            connector: script,
            sleep: { _ in },
            unitRandom: { 0 }
        )
    }

    /// The inbox's list, counting its calls.
    final class Calls: Sendable {
        let count = Mutex(0)
    }

    /// The inbox's list, counting its calls; `rows` gets the call's number.
    func makeInbox(rows: @escaping @Sendable (Int) -> [InboxNotification] = { _ in [] }) -> (InboxModel, Calls) {
        let calls = Calls()
        let service = InboxService(
            list: { [calls] _ in
                let call = calls.count.withLock { $0 += 1; return $0 }
                let rows = rows(call)
                return ListInboxNotificationsResponse(notifications: rows, unreadCount: rows.count)
            },
            setRead: { _, _ in throw CancellationError() },
            markAllRead: {}
        )
        return (InboxModel(service: service), calls)
    }

    @Test func sharedWatchReconnectsAfterForeground() async throws {
        let harness = Harness()
        harness.settings = NotificationSettings(questions: true, buildFailures: true)
        let notifier = harness.notifier()
        // By the reconnect the server lists the frame the socket brought.
        let rowA = Self.row("a", template: Notifier.buildFailureTemplates[0], created: 100)
        let (inbox, listCalls) = makeInbox { call in call == 1 ? [] : [rowA] }
        await inbox.refresh()
        let script = InboxSocketScript([
            .frames([try frame("a", template: Notifier.buildFailureTemplates[0], created: 100, unread: 1)], thenDrop: true),
            .frames([try frame("b", template: Notifier.agentMessageTemplate, created: 200, unread: 2)], thenDrop: false),
        ])
        let feed = InboxFeed(inbox: inbox, notifier: notifier) { true }
        let run = Task { await feed.run(socket(script).events()) }
        while inbox.notifications?.count != 2 { await Task.yield() }
        run.cancel()
        await run.value

        // One socket for both, unfiltered, opened again after the drop.
        let urls = script.requests.map { $0.url?.absoluteString }
        #expect(urls == Array(repeating: "wss://coder.example.com/api/v2/notifications/inbox/watch?read_status=unread&format=markdown", count: 2))
        #expect(inbox.notifications?.map(\.id) == ["b", "a"])
        #expect(inbox.unreadCount == 2)
        #expect(harness.posted.map(\.kind) == [.buildFailed, .agentMessage])
        // The reconnect read the newest page for what the drop missed.
        #expect(listCalls.count.withLock { $0 } == 2)
    }

    @Test func ignoresNonAlertTemplatesFromSharedWatch() async throws {
        let harness = Harness()
        harness.settings = NotificationSettings(questions: true, buildFailures: true)
        let notifier = harness.notifier()
        let (inbox, _) = makeInbox()
        await inbox.refresh()
        let feed = InboxFeed(inbox: inbox, notifier: notifier) { harness.settings.notifiesAboutAnything }
        feed.receive(Data(try frame("other", template: "00000000-0000-0000-0000-000000000000", created: 100, unread: 1).utf8))
        #expect(harness.posted.isEmpty)
        // With both inbox toggles off the old watch did not run at all.
        harness.settings = NotificationSettings()
        feed.receive(Data(try frame("failed", template: Notifier.buildFailureTemplates[1], created: 200, unread: 2).utf8))
        #expect(harness.posted.isEmpty)
        // The toggles still pick per kind.
        harness.settings = NotificationSettings(questions: false, buildFailures: true)
        feed.receive(Data(try frame("agent", template: Notifier.agentMessageTemplate, created: 300, unread: 3).utf8))
        #expect(harness.posted.isEmpty)
        feed.receive(Data(try frame("failed2", template: Notifier.buildFailureTemplates[0], created: 400, unread: 4).utf8))
        #expect(harness.posted.map(\.identifier) == ["inbox.failed2"])
        // The inbox lists every one of them.
        #expect(inbox.notifications?.map(\.id) == ["failed2", "agent", "failed", "other"])
        // Nothing is posted where there is no notifier (the demo).
        let quiet = InboxFeed(inbox: inbox, notifier: nil) { true }
        quiet.receive(Data(try frame("failed3", template: Notifier.buildFailureTemplates[0], created: 500, unread: 5).utf8))
        #expect(harness.posted.count == 1)
    }

    @Test func sharedWatchStopsWhenUnauthorized() async {
        let (inbox, _) = makeInbox()
        let script = InboxSocketScript([.reject(status: 401)])
        let feed = InboxFeed(inbox: inbox, notifier: nil) { true }
        await feed.run(socket(script).events())
        #expect(script.requests.count == 1)
    }
}
