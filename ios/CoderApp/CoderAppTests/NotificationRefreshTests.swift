import CoderAPI
import CoderAuth
import CoderDemo
import CoderModels
import CoderNotifications
import Foundation
import Synchronization
import Testing
@testable import CoderApp

actor RefreshServer: HTTPTransport {
    let user: User
    var chat: Chat
    var additionalChats: [Chat] = []
    var failures: [InboxNotification] = []
    var requests: [URLRequest] = []
    var offline: String?
    var backoff = false
    var paused = false
    var answered = false
    var bashQuestion = false
    var bashQuestionAfterUser = false
    var nestedStatus = 200
    var messageFails = false
    var answersChecks = false
    var workspace: Workspace
    var bodies: [String] = []
    private var response: CheckedContinuation<Void, Never>?

    init() async throws {
        let demo = try DemoServer()
        user = demo.user
        var row = try await demo.makeClient().send(API.getChats(limit: 50, offset: 0))[0]
        row.id = "same"
        row.ownerID = user.id
        row.parentChatID = nil
        row.archived = false
        row.status = .running
        row.hasUnread = false
        chat = row
        var space = try await demo.makeClient().send(API.getWorkspaces(q: "", limit: 1, offset: 0)).workspaces[0]
        space.id = "workspace"
        space.ownerID = user.id
        space.dormantAt = nil
        space.latestBuild.status = .failed
        space.latestBuild.transition = .start
        space.latestBuild.hasExternalAgent = nil
        workspace = space
    }

    func answer() { answered = true }
    func setWaitingForAnswer(_ waits: Bool?) {
        chat.forkActivity = waits.map { value in
            let data = try! JSONSerialization.data(withJSONObject: ["waits_for_answer": value])
            return try! JSONDecoder().decode(Chat.ForkChatActivity.self, from: data)
        }
    }
    func setAdditionalChats(_ chats: [Chat]) { additionalChats = chats }
    func chatCopy(id: String) -> Chat {
        var copy = chat
        copy.id = id
        copy.title = "Chat \(id)"
        return copy
    }
    func askInsideBash(_ status: Int = 200) {
        bashQuestion = true
        nestedStatus = status
    }
    func askInsideBashAfterUser() {
        bashQuestion = true
        bashQuestionAfterUser = true
    }
    func failNextMessageRead() { messageFails = true }
    func build(_ transition: WorkspaceTransition, at date: Date) {
        workspace.latestBuild.transition = transition
        workspace.latestBuild.createdAt = Timestamp(date: date)
    }

    func finish(at date: Date) {
        chat.status = .waiting
        chat.hasUnread = true
        failures = [InboxNotification(
            id: "failure", userID: user.id, templateID: "381df2a9-c0c0-4749-420f-80a9280c66f9", targets: ["workspace"],
            title: "Build failed", content: "Failed", readAt: nil, createdAt: Timestamp(date: date)
        )]
    }
    func finishQuestion(at date: Date) {
        chat.status = .waiting
        chat.hasUnread = true
        chat.updatedAt = Timestamp(date: date)
    }

    private var losesAfterInterrupt = false
    func loseAfterInterrupt() { losesAfterInterrupt = true }
    func archive() { chat.archived = true }
    func set(_ status: ChatStatus) { chat.status = status }
    func disconnect(_ host: String) { offline = host }
    func throttle() { backoff = true }
    func hold() { paused = true }
    func answerChecks() { answersChecks = true }
    var waiting: Bool { response != nil }
    func resume() { response?.resume(); response = nil }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = request.url!
        if url.host() == offline { throw URLError(.notConnectedToInternet) }
        if paused {
            paused = false
            await withCheckedContinuation { response = $0 }
        }
        if backoff {
            return (Data(), HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "7200"])!)
        }
        if url.path() == "/api/v2/chats/fork/same/nested-calls" {
            let asyncField = bashQuestionAfterUser ? "\"async\":true," : ""
            let data = nestedStatus == 200 ? Data(#"""
            {"calls":[{"key":{"assistant_message_id":9,"provider_call_id":"bash-q","request_id":"33333333-3333-4333-8333-333333333333"},
            "tool_id":"builtin:ask_user_question","state":"completed","seq":1,
            "input":{\#(asyncField)"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]},
            "result":{"status":"completed","content":[{"type":"json","json":{\#(asyncField)"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}}]},
            "created_at":"2026-11-20T10:00:09Z"}]}
            """#.utf8) : Data()
            return (data, HTTPURLResponse(url: url, statusCode: nestedStatus, httpVersion: nil, headerFields: nil)!)
        }
        if request.httpMethod == "GET", url.path() == "/api/v2/chats/same/messages", messageFails {
            messageFails = false
            return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        if request.httpMethod == "GET", url.path().hasSuffix("/messages"), url.path() != "/api/v2/chats/same/messages" {
            let id = url.path().split(separator: "/").dropLast().last!
            let data = Data(#"{"messages":[{"id":9,"chat_id":"\#(id)","created_at":"2026-11-20T10:00:00Z","role":"assistant","content":[{"type":"tool-call","tool_call_id":"q","tool_name":"ask_user_question","args":{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}}]}],"queued_messages":[],"has_more":false}"#.utf8)
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let data: Data
        if request.httpMethod == "POST" { bodies.append(url.path() + " " + String(decoding: request.httpBody ?? Data(), as: UTF8.self)) }
        switch url.path() {
        case "/api/v2/workspaces/workspace": data = try WireJSON.encoder.encode(workspace)
        case "/api/v2/workspaces/workspace/builds": data = try WireJSON.encoder.encode(workspace.latestBuild)
        case "/api/v2/chats/same/messages" where request.httpMethod == "POST": data = Data("{}".utf8)
        case "/api/v2/chats/same/messages" where answered:
            data = Data(#"""
            {"messages":[{"id":10,"chat_id":"same","created_at":"2026-11-20T10:01:00Z","role":"user","content":[{"type":"text","text":"Postgres"}]}],
            "queued_messages":[],"has_more":false}
            """#.utf8)
        case "/api/v2/buildinfo" where answersChecks:
            data = Data(#"{"external_url":"https://github.com/coder/coder","version":"v2.39.4","dashboard_url":"https://one.test","telemetry":false,"workspace_proxy":false,"agent_api_version":"1.0","provisioner_api_version":"1.20","upgrade_message":"","deployment_id":"d"}"#.utf8)
        case "/oauth2": data = Data(#"{"access_token":"next","refresh_token":"next","token_type":"bearer","expires_in":3600}"#.utf8)
        case "/api/v2/users/me": data = try WireJSON.encoder.encode(user)
        case "/api/v2/chats/same/interrupt":
            chat.status = .interrupting
            data = try WireJSON.encoder.encode(chat)
            chat.status = .waiting
            if losesAfterInterrupt { offline = url.host() }
        case "/api/v2/chats/same": data = try WireJSON.encoder.encode(chat)
        case "/api/v2/chats": data = try WireJSON.encoder.encode([chat] + additionalChats)
        case "/api/v2/notifications/inbox": data = try WireJSON.encoder.encode(ListInboxNotificationsResponse(notifications: failures))
        case "/api/v2/chats/same/messages" where bashQuestionAfterUser:
            data = Data(#"""
            {"messages":[
            {"id":12,"chat_id":"same","created_at":"2026-11-20T10:02:00Z","role":"assistant","content":[{"type":"text","text":"Done."}]},
            {"id":11,"chat_id":"same","created_at":"2026-11-20T10:01:30Z","role":"user","content":[{"type":"text","text":"Continue"}]},
            {"id":10,"chat_id":"same","created_at":"2026-11-20T10:01:00Z","role":"tool","content":[
            {"type":"tool-result","tool_call_id":"bash-q","tool_name":"bash","result":{"output":"bash result"},"is_error":false}]},
            {"id":9,"chat_id":"same","created_at":"2026-11-20T10:00:09Z","role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"bash-q","tool_name":"bash","args":{"command":"coder tool ask_user_question --json '{}'","description":"Interactive"}}]},
            {"id":8,"chat_id":"same","created_at":"2026-11-20T10:00:08Z","role":"user","content":[{"type":"text","text":"Ask"}]}],
            "queued_messages":[],"has_more":false}
            """#.utf8)
        case "/api/v2/chats/same/messages" where bashQuestion:
            data = Data(#"""
            {"messages":[
            {"id":10,"chat_id":"same","created_at":"2026-11-20T10:01:00Z","role":"tool","content":[
            {"type":"tool-result","tool_call_id":"bash-q","tool_name":"bash","result":{"output":"bash result"},"is_error":false}]},
            {"id":9,"chat_id":"same","created_at":"2026-11-20T10:00:09Z","role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"bash-q","tool_name":"bash","args":{"command":"coder tool ask_user_question --json '{}'","description":"Interactive"}}]},
            {"id":8,"chat_id":"same","created_at":"2026-11-20T10:00:08Z","role":"user","content":[{"type":"text","text":"Ask"}]}],
            "queued_messages":[],"has_more":false}
            """#.utf8)
        case "/api/v2/chats/same/messages":
            data = Data(#"""
            {"messages":[{"id":9,"chat_id":"same","created_at":"2026-11-20T10:00:00Z","role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"q","tool_name":"ask_user_question","args":{"questions":[
            {"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}}
            ]}],"queued_messages":[],"has_more":true,"turn_start_id":1}
            """#.utf8)
        default: throw URLError(.unsupportedURL)
        }
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private final class RefreshNotificationState: Sendable {
    let shown = Mutex<Set<String>>([])
}

@MainActor
final class RefreshHarness {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let server: RefreshServer
    let app: AppModel
    let start = Date()
    var permitted = true
    var alerts: [(LocalAlert, String)] = []
    var withdrawn: [String] = []
    private let notificationState = RefreshNotificationState()
    var shown: Set<String> {
        get { notificationState.shown.withLock { $0 } }
        set { notificationState.shown.withLock { $0 = newValue } }
    }
    lazy var worker = NotificationRefresh(
        defaults: defaults, authorized: { [unowned self] in permitted },
        post: { [unowned self] in alerts.append(($0, $1)) },
        isShown: { [state = notificationState] identifier, accountID in
            state.shown.withLock { $0.contains(accountID + "." + identifier) }
        },
        withdraw: { [unowned self] identifier, accountID in
            let identifier = accountID + "." + identifier
            self.withdrawn.append(identifier)
            _ = self.notificationState.shown.withLock { $0.remove(identifier) }
        }
    )

    init(quickActions: QuickActions? = nil) async throws {
        server = try await RefreshServer()
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: server)
        app = AppModel(auth: auth, defaults: defaults, quickActions: quickActions)
    }

    @discardableResult
    func add(_ host: String, _ settings: NotificationSettings) throws -> SavedAccount {
        let auth = app.auth
        let deployment = DeploymentID(baseURL: URL(string: "https://\(host)")!)!
        let endpoint = deployment.baseURL.appending(path: "oauth2")
        try auth.vault.setRegistration(ClientRegistration(
            clientID: "client", registrationAccessToken: "registration", registrationClientURI: endpoint, redirectURI: "coder-ios://oauth",
            endpoints: OAuth2Endpoints(issuer: deployment.baseURL, authorization: endpoint, token: endpoint, revocation: nil, registration: nil)
        ), for: deployment)
        try auth.vault.setTokens(TokenSet(accessToken: host, refreshToken: nil, expiresAt: nil, scope: nil), for: deployment)
        let account = SavedAccount(deployment: deployment, userID: server.user.id, username: "a", name: "A", avatarURL: nil, lastUsedAt: .now, signedOut: false)
        auth.accounts.upsert(account)
        settings.save(to: defaults, scope: account.notificationScope)
        return account
    }

    func next() async -> Date? { await worker.next(in: app, now: start) }
    func run(_ seconds: TimeInterval) async -> Bool { await worker.run(in: app, now: start.addingTimeInterval(seconds)) }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct NotificationRefreshTests {
    @Test func boundedReadsAndNoReplays() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true, finishedTurns: true, buildFailures: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        #expect(await h.run(900))
        #expect(h.alerts.isEmpty)
        await h.server.finish(at: h.start.addingTimeInterval(1000))
        #expect(await h.run(1800))
        #expect(await h.run(2700))
        #expect(h.alerts.map { $0.0.kind } == [.question, .buildFailed])
        #expect(h.alerts.first?.0.body == "Which database?")
        #expect(h.alerts.first?.0.action == .answer(chatID: "same", toolID: "q", choices: ["Postgres"]))
        guard case .retryBuild("workspace", let failedAt)? = h.alerts.last?.0.action else { Issue.record("no retry"); return }
        // The wire rounds the time.
        #expect(abs(failedAt.timeIntervalSince(h.start.addingTimeInterval(1000))) < 1)
        let requests = await h.server.requests
        #expect(requests.count == 7)
        #expect(requests.allSatisfy { $0.httpMethod == "GET" })
        let queries = requests.map { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)!.queryItems ?? [] }
        #expect(requests[0].url?.query(percentEncoded: true) == "limit=50&offset=0&q=archived%3Afalse+source%3Acreated_by_me")
        #expect(queries[1] == [URLQueryItem(name: "templates", value: Notifier.inboxTemplates.joined(separator: ",")), URLQueryItem(name: "read_status", value: "unread")])
        #expect(queries[4] == [URLQueryItem(name: "limit", value: "50")])
    }

    @Test func backgroundFindsAQuestionInsideBash() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true, finishedTurns: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        #expect(await h.run(900))
        await h.server.finish(at: h.start.addingTimeInterval(1000))
        await h.server.askInsideBash()
        #expect(await h.run(1800))
        #expect(h.alerts.map { $0.0.kind } == [.question])
        #expect(h.alerts.first?.0.body == "Which database?")
    }

    @Test func runningQuestionAlertsOnceInBackground() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        await h.server.askInsideBashAfterUser()
        await h.server.setWaitingForAnswer(true)
        #expect(await h.run(900))
        #expect(h.alerts.map { $0.0.kind } == [.question])
        #expect(await h.run(1800))
        #expect(h.alerts.map { $0.0.kind } == [.question])
    }

    @Test func threeFinishedChatsUseTheWholeReadBudget() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        var finished = [
            await h.server.chatCopy(id: "finished1"),
            await h.server.chatCopy(id: "finished2"),
            await h.server.chatCopy(id: "finished3"),
        ]
        await h.server.setAdditionalChats(finished)
        #expect(await h.run(900))
        for index in finished.indices {
            finished[index].status = .waiting
            finished[index].hasUnread = true
            finished[index].updatedAt = Timestamp(date: h.start.addingTimeInterval(1000))
        }
        await h.server.setAdditionalChats(finished)
        await h.server.setWaitingForAnswer(true)
        #expect(await h.run(1800))
        let requests = await h.server.requests
        let messagePaths = requests.map { $0.url?.path() }.compactMap { $0 }.filter { $0.hasSuffix("/messages") }
        #expect(messagePaths.count == 3)
        #expect(!messagePaths.contains("/api/v2/chats/same/messages"))
    }

    @Test func runningChatWithoutActivityFlagIsNotRead() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        await h.server.setWaitingForAnswer(nil)
        #expect(await h.run(900))
        #expect(await h.run(1800))
        let requests = await h.server.requests
        #expect(!requests.contains { $0.url?.path().hasSuffix("/messages") == true })
        #expect(requests.filter { $0.url?.path() == "/api/v2/chats" }.count == 2)
    }

    @Test(arguments: [true, false])
    func aQuestionThatIsStillShownKeepsItsAlert(shown: Bool) async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true, finishedTurns: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        await h.server.askInsideBashAfterUser()
        await h.server.setWaitingForAnswer(true)
        #expect(await h.run(900))
        #expect(h.alerts.map { $0.0.kind } == [.question])
        let alert = try #require(h.alerts.first)
        let identifier = alert.1 + "." + alert.0.identifier
        h.shown = shown ? [identifier] : []
        await h.server.finishQuestion(at: h.start.addingTimeInterval(1000))
        #expect(await h.run(1800))
        let expected: [LocalAlert.Kind] = shown ? [.question] : [.question, .finishedTurn]
        #expect(h.alerts.map { $0.0.kind } == expected)
        #expect(h.withdrawn.isEmpty)
    }

    @Test func anAnsweredQuestionLosesItsAlertInBackground() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        await h.server.askInsideBashAfterUser()
        await h.server.setWaitingForAnswer(true)
        #expect(await h.run(900))
        #expect(h.alerts.map { $0.0.kind } == [.question])
        let alert = try #require(h.alerts.first)
        let identifier = alert.1 + "." + alert.0.identifier
        h.shown = [identifier]
        await h.server.answer()
        await h.server.setWaitingForAnswer(false)
        #expect(await h.run(1800))
        #expect(h.withdrawn == [identifier])
        #expect(h.alerts.map { $0.0.kind } == [.question])
    }

    @Test func aFailedReadOfARunningChatDoesNotFailTheCheck() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        await h.server.askInsideBashAfterUser()
        await h.server.setWaitingForAnswer(true)
        await h.server.failNextMessageRead()
        #expect(await h.run(900))
        #expect(h.alerts.isEmpty)
        #expect(await h.run(1800))
        #expect(h.alerts.map { $0.0.kind } == [.question])
    }

    @Test func aFailedNestedQuestionReadDefersTheChat() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true, finishedTurns: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        #expect(await h.run(900))
        await h.server.finish(at: h.start.addingTimeInterval(1000))
        await h.server.askInsideBash(500)
        #expect(await !h.run(1800))
        #expect(h.alerts.isEmpty)
    }

    @Test func anOlderBashQuestionAlertsOnlyOnce() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true, finishedTurns: true))
        #expect(await h.next() == h.start.addingTimeInterval(900))
        #expect(await h.run(900))
        await h.server.finish(at: h.start.addingTimeInterval(1000))
        await h.server.askInsideBashAfterUser()
        #expect(await h.run(1800))
        #expect(h.alerts.map { $0.0.kind } == [.question])
        #expect(h.alerts.first?.0.body == "Which database?")

        await h.server.set(.running)
        #expect(await h.run(2700))
        await h.server.set(.waiting)
        #expect(await h.run(3600))
        #expect(h.alerts.map { $0.0.kind } == [.question, .finishedTurn])
    }

    @Test func eligibilityAndIndependentAccounts() async throws {
        let h = try await RefreshHarness()
        try h.add("off.test", .init(completionSound: true))
        #expect(await h.next() == nil)
        let a = try h.add("one.test", .init(finishedTurns: true))
        let b = try h.add("two.test", .init(finishedTurns: true, interval: .thirtyMinutes))
        h.permitted = false
        #expect(await h.next() == nil)
        h.permitted = true
        #expect(await h.next() == h.start.addingTimeInterval(900))
        #expect(await h.run(900))
        #expect(await h.run(900))
        #expect(await h.server.requests.count == 1)
        #expect(await h.run(1800))
        await h.server.finish(at: h.start.addingTimeInterval(2000))
        #expect(await h.run(3600))
        #expect(h.alerts.map { $0.0.identifier } == ["chat.same", "chat.same"])
        #expect(Set(h.alerts.map { $0.1 }).count == 2)
        #expect(h.app.accountSession == nil)
        let id = try #require(NotificationSchedule(scope: a.notificationScope, defaults: h.defaults).identifier)
        h.app.select(b)
        await h.app.openNotification(.chat(id: "denied", voiceMode: false), accountID: id)?.value
        #expect(h.app.accountSession?.account.deployment == b.deployment)
        #expect(h.app.accountSession?.externalRoute == nil)
        await h.app.openNotification(.chat(id: "same", voiceMode: false), accountID: id)?.value
        #expect(h.app.accountSession?.account.deployment == a.deployment)
        #expect(h.app.accountSession?.externalRoute == .chat(id: "same", voiceMode: false))
        h.app.select(b)
        await h.app.remove(a)
        #expect(h.app.openNotification(.agents, accountID: id) == nil)
        #expect(h.app.accountSession?.account.deployment == b.deployment)
        #expect(h.app.accountSession?.externalRoute == nil)
    }

    @Test func aLockedTapWaitsForUnlock() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init(finishedTurns: true))
        let id = NotificationSchedule(scope: account.notificationScope, defaults: h.defaults).deliveryID()
        h.app.isLocked = true
        #expect(h.app.openNotification(.agents, accountID: id) == nil)
        #expect(await h.server.requests.isEmpty)
        h.app.isLocked = false
        while h.app.accountSession?.externalRoute == nil { try Task.checkCancellation(); await Task.yield() }
        #expect(h.app.accountSession?.externalRoute == .agents)
    }

    @Test func questionsOnlyStillAsksTheInbox() async throws {
        let h = try await RefreshHarness()
        try h.add("one.test", .init(questions: true))
        let signedOut = try h.add("two.test", .init(buildFailures: true))
        h.app.auth.accounts.markSignedOut(signedOut.deployment)
        _ = await h.next()
        #expect(await h.run(900))
        let requests = await h.server.requests
        #expect(requests.map { $0.url?.absoluteString } == [
            "https://one.test/api/v2/chats?limit=50&offset=0&q=archived%3Afalse+source%3Acreated_by_me",
            "https://one.test/api/v2/notifications/inbox?templates=\(Notifier.agentMessageTemplate)&read_status=unread"
        ])
    }

    @Test func failedAccountDoesNotBlockOtherAccountsAndBackoffSurvivesEdits() async throws {
        let h = try await RefreshHarness()
        try h.add("vpn.test", .init(finishedTurns: true))
        let b = try h.add("two.test", .init(finishedTurns: true))
        _ = await h.next()
        await h.server.disconnect("vpn.test")
        #expect(await !h.run(900))
        await h.server.finish(at: h.start.addingTimeInterval(1200))
        #expect(await !h.run(1800))
        #expect(h.alerts.map { $0.0.kind } == [.finishedTurn])
        await h.server.throttle()
        #expect(await !h.run(2700))
        let schedule = NotificationSchedule(scope: b.notificationScope, defaults: h.defaults)
        #expect(schedule.due(for: .fifteenMinutes, now: h.start) >= h.start.addingTimeInterval(7200))
    }

    @Test(arguments: ["logout", "cancel", "permission"])
    func staleResponsesDoNotDeliver(reason: String) async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init(finishedTurns: true))
        _ = await h.next()
        #expect(await h.run(900))
        await h.server.finish(at: h.start.addingTimeInterval(1200))
        await h.server.hold()
        let work = Task { await h.run(1800) }
        while await !h.server.waiting { try Task.checkCancellation(); await Task.yield() }
        #expect(await h.run(1800))
        #expect(await h.server.requests.count == 2)
        switch reason {
        case "logout": await h.app.remove(account)
        case "cancel": work.cancel()
        default: h.permitted = false
        }
        await h.server.resume()
        #expect(await !work.value)
        #expect(h.alerts.isEmpty)
    }
}
