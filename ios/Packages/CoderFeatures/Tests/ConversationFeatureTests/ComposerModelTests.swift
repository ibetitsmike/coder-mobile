import CoderAPI
import CoderAuth
import CoderModels
import CoderRealtime
import CoderTestSupport
import CoderVoice
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// One request the composer made, in the order it reached the service.
enum ComposerCall: Hashable, Sendable {
    case send(String)
    case edit(Int64, String)
    case interrupt
    case deleteQueued(Int64)
    case promoteQueued(Int64)
    case editQueued(Int64, String)
    case updateChat(String)
    case compact
    case clear
    case refreshContext
    case updateThreshold(String, Int)
    case deleteThreshold(String)
}

/// Records requests as their encoded wire bodies and serves the chat record,
/// which `updateChat` and a plan-clearing send change as the server would.
final class ComposerServer: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ComposerCall] = []
    private var failures: [String: any Error] = [:]
    private var reply: CreateChatMessageResponse?
    private var record: Chat
    /// Runs while `updateChat` is on its way.
    @MainActor var duringUpdate: (() -> Void)?

    init(chat: Chat) { record = chat }

    var calls: [ComposerCall] { lock.withLock { recorded } }
    var chat: Chat { lock.withLock { record } }

    func fail(_ name: String, with error: any Error) { lock.withLock { failures[name] = error } }

    /// The reply each send returns.
    var sendReply: CreateChatMessageResponse? {
        get { lock.withLock { reply } }
        set { lock.withLock { reply = newValue } }
    }

    /// Changes the record as a server-side event would, without a request.
    func update(_ change: (inout Chat) -> Void) { lock.withLock { change(&record) } }

    func handle(_ name: String, _ call: ComposerCall, update: (inout Chat) -> Void = { _ in }) throws {
        try lock.withLock {
            recorded.append(call)
            if let error = failures[name] { throw error }
            update(&record)
        }
    }
}

func wireBody<T: Encodable>(_ value: T) -> String {
    String(decoding: try! WireJSON.encoder.encode(value), as: UTF8.self)
}

let ownerID = "10000023-0000-4000-8000-000000000035"
let glmID = "100000aa-0000-4000-8000-000000000170"
let opusID = "10000058-0000-4000-8000-000000000088"
/// The newest user message of the captured page.
let historyMessageID: Int64 = 767_086

/// A composer over a loaded conversation of the captured `no-children` chat,
/// with the captured model catalog and a stream that stays open.
@MainActor
final class ComposerFixture {
    let server: ComposerServer
    let cache = QueryCache()
    let drafts: DraftStorage
    let conversation: ConversationModel
    let composer: ComposerModel
    private var run: Task<Void, Never>?

    init(
        chat overrides: [String: Any] = [:],
        queued: [[String: Any]] = [],
        messages: [[String: Any]]? = nil,
        mcpServers: [[String: Any]] = [],
        dictation: (any DictationEngine)? = nil,
        drafts: DraftStorage = .inMemory(),
        workspaces: (@Sendable () async throws -> WorkspacesResponse)? = nil,
        uploadWorkspaceFile: @escaping @Sendable (String, String, Data, @escaping @Sendable (Double) -> Void) async throws -> UploadChatWorkspaceFileResponse = { _, _, _, _ in
            throw CancellationError()
        },
        startWorkspace: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw CancellationError() },
        refreshContext: (@Sendable () async throws -> Void)? = nil,
        compactionThresholds: @escaping @Sendable () async throws -> UserChatCompactionThresholds = { throw CancellationError() },
        modelOverrides: @escaping @Sendable (String) async throws -> ChatModelOverridesResponse = { _ in throw CancellationError() },
        prompts: @escaping @Sendable () async throws -> ChatPromptsResponse = { throw CancellationError() },
        canUpdateChat: @escaping @Sendable (AuthorizationRequest) async throws -> Bool = { _ in true },
        fetchNestedCalls: ChatNestedCallsFetch? = nil,
        getWorkspaceRequest: @escaping @Sendable () async throws -> ChatWorkspaceRequest? = { nil },
        answerWorkspaceRequest: @escaping @Sendable (AnswerChatWorkspaceRequest) async throws -> Void = { _ in },
        copies: SavedCopies? = nil,
        streamEvents: (@Sendable (
            _ snapshotVersion: @escaping @Sendable () async -> Int64,
            _ trigger: ReconnectTrigger
        ) -> AsyncStream<RealtimeEvent>)? = nil
    ) throws {
        self.drafts = drafts
        var chatJSON = try JSONSerialization.jsonObject(with: Fixture.data("chat", "no-children")) as! [String: Any]
        chatJSON.merge(overrides) { $1 }
        let chat = try WireJSON.decoder.decode(Chat.self, from: JSONSerialization.data(withJSONObject: chatJSON))
        var pageJSON = try JSONSerialization.jsonObject(with: Fixture.data("chat-messages", "no-children")) as! [String: Any]
        pageJSON["queued_messages"] = queued.map { row in
            ["chat_id": chat.id, "created_at": "2026-11-14T10:00:00Z"].merging(row) { $1 }
        }
        if let messages {
            pageJSON["messages"] = messages.map { ["chat_id": chat.id, "created_at": "2026-11-14T10:00:00Z"].merging($0) { $1 } }
            pageJSON["has_more"] = false
        }
        let page = try WireJSON.decoder.decode(ChatMessagesResponse.self, from: JSONSerialization.data(withJSONObject: pageJSON))
        let catalog = try JSONSerialization.jsonObject(with: Fixture.data("chat-models", "captured-local")) as! [String: Any]
        let models = try WireJSON.decoder.decode(
            OrganizationChatModelsResponse.self,
            from: JSONSerialization.data(withJSONObject: catalog["body"]!)
        )
        let servers = try WireJSON.decoder.decode([MCPServerConfig].self, from: JSONSerialization.data(withJSONObject: mcpServers.map {
            mcpServerJSON(organizationID: chat.organizationID).merging($0) { $1 }
        }))
        let captured = try Self.capturedWorkspaces()
        let server = ComposerServer(chat: chat)
        self.server = server
        let chatID = chat.id
        conversation = ConversationModel(
            chatID: chatID,
            service: ConversationService(
                getChat: { server.chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: streamEvents ?? { _, _ in AsyncStream { _ in } },
                fetchNestedCalls: fetchNestedCalls
            ),
            cache: cache,
            registry: ChatStoreRegistry(),
            copies: { copies }
        )
        composer = ComposerModel(
            conversation: conversation,
            service: ComposerService(
                sendMessage: { request in
                    try server.handle("send", .send(wireBody(request))) { chat in
                        if request.planMode == "" { chat.planMode = nil }
                    }
                    return server.sendReply
                },
                editMessage: { id, request in
                    try server.handle("edit", .edit(id, wireBody(request)))
                },
                interrupt: {
                    try server.handle("interrupt", .interrupt)
                    return server.chat
                },
                deleteQueued: { try server.handle("deleteQueued", .deleteQueued($0)) },
                promoteQueued: { try server.handle("promoteQueued", .promoteQueued($0)) },
                editQueued: { id, request in try server.handle("editQueued", .editQueued(id, wireBody(request))) },
                updateChat: { request in
                    await MainActor.run { server.duringUpdate?() }
                    try server.handle("updateChat", .updateChat(wireBody(request))) { chat in
                        if let planMode = request.planMode { chat.planMode = planMode == "plan" ? .plan : nil }
                        if let workspaceID = request.workspaceID { chat.workspaceID = workspaceID == nilUUID ? nil : workspaceID }
                    }
                },
                getModels: { _ in models },
                uploadFile: { _, _, _, _ in throw CancellationError() },
                uploadWorkspaceFile: uploadWorkspaceFile,
                fetchFileText: { _ in throw CancellationError() },
                getPreferences: { throw CancellationError() },
                getPrompts: prompts,
                slash: ComposerSlashService(
                    compact: {
                        try server.handle("compact", .compact)
                        return server.chat
                    },
                    clear: {
                        try server.handle("clear", .clear)
                        return server.chat
                    }
                ),
                plusMenu: ComposerPlusMenuService(
                    mcpServers: { _ in servers },
                    workspaces: workspaces ?? { captured }
                ),
                refreshContext: {
                    if let refreshContext { try await refreshContext() }
                    try server.handle("refreshContext", .refreshContext) { chat in
                        chat.context?.dirty = false
                        chat.context?.error = nil
                    }
                    return server.chat
                },
                getCompactionThresholds: compactionThresholds,
                getModelOverrides: modelOverrides,
                updateCompactionThreshold: { try server.handle("updateThreshold", .updateThreshold($0, $1)) },
                deleteCompactionThreshold: { try server.handle("deleteThreshold", .deleteThreshold($0)) },
                canUpdateChat: canUpdateChat,
                startWorkspace: startWorkspace,
                getWorkspaceRequest: getWorkspaceRequest,
                answerWorkspaceRequest: answerWorkspaceRequest
            ),
            cache: cache,
            currentUserID: ownerID,
            drafts: drafts,
            dictationEngine: dictation
        )
        cache.setData(.organizationChatModels(organizationID: chat.organizationID), as: OrganizationChatModelsResponse.self) { _ in models }
    }

    static func capturedWorkspaces() throws -> WorkspacesResponse {
        try WireJSON.decoder.decode(WorkspacesResponse.self, from: Fixture.data("workspaces-owner-me", "captured-local"))
    }

    func start() async throws {
        let conversation = conversation
        run = Task { await conversation.run() }
        try await until { conversation.store != nil && conversation.chat != nil }
    }

    func stop() {
        run?.cancel()
    }

    /// Waits for main-actor state that a request settles asynchronously.
    func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }
}

func mcpServerJSON(organizationID: String) -> [String: Any] {
    [
        "id": "s", "organization_id": organizationID, "display_name": "Server", "slug": "server", "description": "", "icon_url": "",
        "transport": "streamable_http", "url": "https://mcp.example.com", "auth_type": "none", "availability": "default_off",
        "enabled": true, "model_intent": false, "allow_in_plan_mode": true, "auth_connected": false,
        "created_at": "2026-11-20T10:00:00Z", "updated_at": "2026-11-20T10:00:00Z",
    ]
}

func textBody(_ text: String, model: String = glmID, busy: String? = nil, planMode: String? = nil) -> String {
    let busyKey = busy.map { #""busy_behavior":"\#($0)","# } ?? ""
    let planKey = planMode.map { #","plan_mode":"\#($0)""# } ?? ""
    return "{" + busyKey
        + #""content":[{"text":"\#(text)","type":"text"}],"mcp_server_ids":["10000063-0000-4000-8000-000000000099"],"model_config_id":"\#(model)""#
        + planKey + #","reasoning_effort":"high"}"#
}

@MainActor
@Suite struct ComposerModelTests {
    @Test func sendPostsTheDraftWithTheChatModelAndClearsTheEditor() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Run the tests again"
        await fixture.composer.send()
        #expect(fixture.server.calls == [.send(textBody("Run the tests again"))])
        #expect(fixture.composer.text == "")
        #expect(!fixture.composer.isSubmissionPending)
        #expect(fixture.composer.keyboardDismissRequest == 1)
    }

    @Test func aSendThatDoesNothingKeepsTheKeyboard() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "  "
        await fixture.composer.send()
        #expect(fixture.server.calls.isEmpty)
        #expect(fixture.composer.keyboardDismissRequest == 0)
    }

    @Test func sendAfterTurnNamesTheQueueLaneWhileBusy() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.isBusy)
        #expect(fixture.composer.primaryAction == .stop)
        fixture.composer.text = "Then update the docs"
        #expect(fixture.composer.primaryAction == .send)
        #expect(fixture.composer.offersSendAfterTurn)
        await fixture.composer.send(busyBehavior: .queue)
        #expect(fixture.server.calls == [.send(textBody("Then update the docs", busy: "queue"))])
        #expect(fixture.composer.keyboardDismissRequest == 1)
    }

    @Test func aSendsReplyEndsExactlyItsPendingRow() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch { $0.applyServerChatStatus(.running) }
        fixture.server.sendReply = CreateChatMessageResponse(queuedMessageID: 900)
        fixture.composer.text = "Then update the docs"
        await fixture.composer.send(busyBehavior: .queue)
        func row(_ id: Int64) -> ChatQueuedMessage {
            ChatQueuedMessage(id: id, chatID: fixture.composer.chatID, content: [.text(ChatTextPart(text: "Then update the docs"))], busyBehavior: .queue, createdAt: Timestamp(date: Date()))
        }
        func pendingRows() -> Int { store.view.queuedMessages.filter { isPendingRowID($0.id) }.count }
        #expect(pendingRows() == 1)
        // Another device queued the same text: not this send's row.
        store.batch { $0.setQueuedMessages([row(899)]) }
        #expect(pendingRows() == 1)
        store.batch { $0.setQueuedMessages([row(899), row(900)]) }
        #expect(pendingRows() == 0)
        #expect(store.view.queuedMessages.map(\.id) == [899, 900])
    }

    @Test func aFailedSendPutsTheTextBack() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("send", with: APIError.http(status: 500, response: nil, body: nil))
        fixture.composer.text = "Try this"
        await fixture.composer.send()
        #expect(fixture.server.calls.count == 1)
        #expect(fixture.composer.text == "Try this")
        #expect(fixture.composer.recentModelIDs.isEmpty)
    }

    @Test func thePickedModelAndEffortGoOnTheSend() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.selectModel(opusID)
        fixture.composer.selectReasoningEffort("low")
        #expect(fixture.composer.recentModelIDs.isEmpty)
        fixture.composer.text = "Hi"
        await fixture.composer.send()
        #expect(fixture.composer.recentModelIDs == [opusID])
        let body = textBody("Hi", model: opusID).replacingOccurrences(of: #""reasoning_effort":"high""#, with: #""reasoning_effort":"low""#)
        #expect(fixture.server.calls == [.send(body)])
    }

    @Test func anEmptySendDeliversTheQueueHeadNow() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.loadQueuePermission()
        #expect(fixture.composer.sendsQueueHead)
        #expect(fixture.composer.isPrimaryActionEnabled)
        await fixture.composer.send()
        #expect(fixture.server.calls == [.promoteQueued(7)])
        #expect(fixture.composer.keyboardDismissRequest == 1)
    }

    @Test func deletingARowAlreadyGoneIsNotAnError() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("deleteQueued", with: APIError.http(status: 404, response: nil, body: nil))
        await fixture.composer.deleteQueued(7)
        #expect(fixture.server.calls == [.deleteQueued(7)])
        #expect(fixture.composer.notice == nil)
    }

    @Test func aFailedDeleteShowsANotice() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("deleteQueued", with: APIError.http(status: 500, response: nil, body: nil))
        await fixture.composer.deleteQueued(7)
        #expect(fixture.composer.notice?.style == .error)
    }

    @Test func editingAQueuedRowMarksItThenSavesTheNewText() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "my draft"
        fixture.composer.editQueued(7)
        #expect(fixture.composer.target == .queued(rowID: 7))
        #expect(fixture.composer.text == "Also add a changelog entry")
        try await fixture.until { fixture.server.calls.count == 1 }
        #expect(fixture.server.calls == [.editQueued(7, #"{"editing":true}"#)])

        fixture.composer.text = "Also add a release note"
        await fixture.composer.send()
        #expect(fixture.server.calls.last == .editQueued(7, #"{"content":[{"text":"Also add a release note","type":"text"}],"editing":false}"#))
        #expect(fixture.composer.text == "my draft")
    }

    @Test func aHistoryEditKeepsTheOriginalModelUntilThePickerChanges() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.editHistoryMessage(historyMessageID)
        #expect(fixture.composer.isEditingMessage)
        fixture.composer.text = "Edited prompt"
        await fixture.composer.send()
        let mcp = #""mcp_server_ids":["10000063-0000-4000-8000-000000000099"]"#
        #expect(fixture.server.calls == [.edit(historyMessageID, #"{"content":[{"text":"Edited prompt","type":"text"}],"# + mcp + "}")])
        #expect(!fixture.composer.isEditingMessage)
    }

    @Test func aHistoryEditCarriesAModelPickedDuringTheEdit() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.editHistoryMessage(historyMessageID)
        fixture.composer.selectModel(opusID)
        fixture.composer.text = "Edited prompt"
        await fixture.composer.send()
        let mcp = #""mcp_server_ids":["10000063-0000-4000-8000-000000000099"]"#
        #expect(fixture.server.calls == [.edit(
            historyMessageID,
            #"{"content":[{"text":"Edited prompt","type":"text"}],"# + mcp + #","model_config_id":"\#(opusID)"}"#
        )])
    }

    @Test func planModeTurnsOnAndOff() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.setPlanMode(true)
        #expect(fixture.composer.isPlanModeEnabled)
        await fixture.composer.setPlanMode(false)
        #expect(!fixture.composer.isPlanModeEnabled)
        #expect(fixture.server.calls == [.updateChat(#"{"plan_mode":"plan"}"#), .updateChat(#"{"plan_mode":""}"#)])
    }

    @Test func aFailedPlanModeChangeRollsBack() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("updateChat", with: APIError.http(status: 500, response: nil, body: nil))
        await fixture.composer.setPlanMode(true)
        #expect(!fixture.composer.isPlanModeEnabled)
        #expect(fixture.composer.notice?.style == .error)
    }

    @Test func aFailedPlanModeChangeKeepsWhatChangedMeanwhile() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("updateChat", with: APIError.http(status: 500, response: nil, body: nil))
        let chatID = try #require(fixture.conversation.chat?.id)
        fixture.server.duringUpdate = { fixture.cache.patchChat(chatID) { $0.title = "Renamed" } }
        await fixture.composer.setPlanMode(true)
        #expect(!fixture.composer.isPlanModeEnabled)
        #expect(fixture.conversation.chat?.title == "Renamed")
    }

    @Test func implementingThePlanSendsTheFixedTextAndLeavesPlanMode() async throws {
        let fixture = try ComposerFixture(chat: ["plan_mode": "plan"])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.isPlanModeEnabled)
        try await fixture.composer.implementPlan()
        #expect(fixture.server.calls == [.send(textBody("Implement the plan.", planMode: ""))])
        #expect(!fixture.composer.isPlanModeEnabled)
    }

    private var question: QuestionForm {
        QuestionForm(
            toolID: "question", questions: [QuestionPrompt(header: "Scope", question: "Which?", options: [])],
            status: .completed, isOpen: true, previousResponseText: nil
        )
    }

    @Test(arguments: [false, true])
    func anAnswerCanBeEditedAndSentWithoutWaitingForTheTurn(streaming: Bool) async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        let composer = fixture.composer
        composer.text = "unrelated draft"
        #expect(composer.canEditAnswer(to: question))
        if streaming {
            store.batch {
                $0.applyServerChatStatus(.running)
                $0.applyMessageParts([.text(ChatTextPart(text: "Checking the tests"))])
            }
            try #require(store.isStreaming)
            #expect(composer.canEditAnswer(to: question))
        }
        try await composer.submitAnswer("Other: keep both")
        #expect(fixture.server.calls == [.send(textBody("Other: keep both"))])
        #expect(composer.text == "unrelated draft")
        if streaming {
            #expect(store.isStreaming)
            #expect(store.queuedMessages.first?.busyBehavior == .steer)
        }
    }

    @Test func onlyTheLatestCompletedUnansweredQuestionIsEditable() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        var form = question
        form.status = .running
        #expect(!fixture.composer.canEditAnswer(to: form))
        form.status = .completed
        form.isOpen = false
        #expect(!fixture.composer.canEditAnswer(to: form))
        form.isOpen = true
        form.previousResponseText = "Already answered"
        #expect(!fixture.composer.canEditAnswer(to: form))
    }

    @Test func aQueuedAsyncAnswerDisablesEditingUntilTheQueueDropsIt() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(1, asyncAnswerPrefix("question") + "Postgres")])
        try await fixture.start()
        defer { fixture.stop() }
        var form = question
        form.isAsync = true
        #expect(!fixture.composer.canEditAnswer(to: form))
        let store = try #require(fixture.conversation.store)
        store.batch { $0.setQueuedMessages([]) }
        #expect(fixture.composer.canEditAnswer(to: form))
    }

    @Test(arguments: [false, true])
    func asyncAnswerEditingFollowsTheSendResult(fails: Bool) async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch { $0.applyServerChatStatus(.running) }
        if fails { fixture.server.fail("send", with: APIError.http(status: 500, response: nil, body: nil)) }
        var form = question
        form.isAsync = true
        #expect(fixture.composer.canEditAnswer(to: form))
        let answer = asyncAnswerPrefix(form.toolID) + "Postgres"
        if fails {
            do {
                try await fixture.composer.submitAnswer(answer)
                Issue.record("expected the send to fail")
            } catch {
                #expect(error is APIError)
            }
            #expect(fixture.composer.queuedAnswer(to: form) == nil)
            #expect(fixture.composer.canEditAnswer(to: form))
        } else {
            try await fixture.composer.submitAnswer(answer)
            #expect(fixture.composer.queuedAnswer(to: form) == "Postgres")
            #expect(!fixture.composer.canEditAnswer(to: form))
        }
    }

    @Test func aSpokenMessageIsSentAsATurnAndLeavesTheDraft() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "unrelated draft"
        try await fixture.composer.sendSpoken("Run the tests again")
        #expect(fixture.server.calls == [.send(textBody("Run the tests again"))])
        #expect(fixture.composer.text == "unrelated draft")
    }

    @Test func aSpokenMessageWaitsForTheRunningTurn() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.composer.sendSpoken("Then update the docs")
        #expect(fixture.server.calls == [.send(textBody("Then update the docs", busy: "queue"))])
    }

    @Test func stopInterruptsTheTurn() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.interrupt()
        #expect(fixture.server.calls == [.interrupt])
    }

    @Test func aViewerWhoIsNotTheOwnerCannotSend() async throws {
        let fixture = try ComposerFixture(chat: ["owner_id": "00000000-0000-4000-8000-000000000001"])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "hello"
        #expect(fixture.composer.isInputDisabled)
        #expect(!fixture.composer.canEditAnswer(to: question))
        await fixture.composer.send()
        #expect(fixture.server.calls.isEmpty)
    }
}

func queuedRow(_ id: Int64, _ text: String) -> [String: Any] {
    ["id": id, "busy_behavior": "queue", "content": [["type": "text", "text": text]]]
}
