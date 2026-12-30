import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

let nestedFetchRequestID = "33333333-3333-4333-8333-333333333333"
private let nestedFetchPlanRequestID = "44444444-4444-4444-8444-444444444444"
let nestedFetchBashID = "call-bash"

let nestedFetchQuestionInput = JSONValue.object([
    "questions": .array([.object([
        "header": .string("Store"),
        "question": .string("Which database?"),
        "options": .array([.object(["label": .string("Postgres"), "description": .string("")])]),
    ])]),
])

private func nestedFetchMessage(_ id: Int64, _ role: ChatMessageRole, _ content: [ChatMessagePart]) -> ChatMessage {
    ChatMessage(
        id: id, chatID: "c", createdAt: Timestamp(date: Date(timeIntervalSince1970: Double(id))),
        role: role, content: content
    )
}

private func nestedFetchUser(_ id: Int64 = 1) -> ChatMessage {
    nestedFetchMessage(id, .user, [.text(ChatTextPart(text: "Add storage"))])
}

private func nestedFetchBash(
    _ id: Int64,
    callID: String = nestedFetchBashID,
    command: String = "coder tool ask_user_question --json '{}'"
) -> ChatMessage {
    nestedFetchMessage(id, .assistant, [.toolCall(ChatToolCallPart(
        toolCallID: callID, toolName: "bash",
        args: .object(["command": .string(command), "description": .string("Interactive")])
    ))])
}

private func nestedFetchBashPair() -> ChatMessage {
    let parts: [ChatMessagePart] = ["a", "b"].map { callID in
        .toolCall(ChatToolCallPart(
            toolCallID: callID, toolName: "bash",
            args: .object(["command": .string("coder tool ask_user_question --json '{}'"), "description": .string("Interactive")])
        ))
    }
    return nestedFetchMessage(2, .assistant, parts)
}

private func nestedFetchResult(_ id: Int64, callID: String = nestedFetchBashID) -> ChatMessage {
    nestedFetchMessage(id, .tool, [.toolResult(ChatToolResultPart(
        toolCallID: callID, toolName: "bash",
        result: .object(["output": .string("bash result")]), isError: false
    ))])
}

func nestedFetchMessages() -> [ChatMessage] {
    [nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3)]
}

private let nestedFetchAsyncQuestion = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}],"async":true}"#

func nestedFetchTextResult(_ text: String) -> ChatNestedCall.Result {
    .init(status: "completed", content: [.init(type: "text", json: nil, text: text)])
}

func nestedFetchCall(
    assistantMessageID: Int64 = 2,
    requestID: String = nestedFetchRequestID,
    providerCallID: String = nestedFetchBashID,
    toolID: String = "builtin:ask_user_question",
    state: String = "completed",
    input: JSONValue? = nil,
    result: ChatNestedCall.Result? = nil,
    userResult: JSONValue? = nil
) -> ChatNestedCall {
    ChatNestedCall(
        key: .init(
            assistantMessageID: assistantMessageID, providerCallID: providerCallID, requestID: requestID
        ),
        toolID: toolID, rewrittenBy: nil, state: state, seq: 1, input: input, result: result,
        createdAt: Timestamp(date: Date(timeIntervalSince1970: 200)), userResult: userResult
    )
}

private func nestedFetchDirectAsyncQuestion(_ id: Int64, requestID: String = "direct") -> [ChatMessage] {
    let result = try! WireJSON.decoder.decode(JSONValue.self, from: Data(nestedFetchAsyncQuestion.utf8))
    return [
        nestedFetchMessage(id, .assistant, [.toolCall(ChatToolCallPart(
            toolCallID: requestID, toolName: "ask_user_question", args: nestedFetchQuestionInput
        ))]),
        nestedFetchMessage(id + 1, .tool, [.toolResult(ChatToolResultPart(
            toolCallID: requestID, toolName: "ask_user_question", result: result, isError: false
        ))]),
    ]
}

private func nestedFetchChat() throws -> Chat {
    try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
}

private func nestedFetchService(
    chat: Chat,
    messages: [ChatMessage],
    fetch: @escaping ChatNestedCallsFetch
) -> ConversationService {
    let page = ChatMessagesResponse(messages: Array(messages.reversed()), queuedMessages: [], hasMore: false)
    return ConversationService(
        getChat: { chat },
        fetchMessages: { _, _, _ in page },
        streamEvents: { _, _ in AsyncStream { _ in } },
        fetchNestedCalls: fetch
    )
}

@MainActor
private func nestedFetchConversation(
    messages: [ChatMessage],
    fetch: @escaping ChatNestedCallsFetch
) throws -> ConversationModel {
    let chat = try nestedFetchChat()
    return ConversationModel(
        chatID: chat.id,
        service: nestedFetchService(chat: chat, messages: messages, fetch: fetch),
        cache: QueryCache(),
        registry: ChatStoreRegistry()
    )
}

private final class NestedFetchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Int64] = []

    var ids: [Int64] { lock.withLock { recorded } }

    func record(_ id: Int64) {
        lock.withLock { recorded.append(id) }
    }
}

@MainActor
private func nestedFetchUntil(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<600 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("condition not met")
}

@MainActor
private func nestedFetchQuestionID(_ model: ConversationModel) -> String? {
    guard case .question(let form)? = model.transcript?.pendingQuestion?.interaction else { return nil }
    return form.toolID
}

@Suite("Nested bash call fetching")
@MainActor
struct NestedCallsFetchTests {
    @Test func aChatWithoutAMatchingBashCallNeverFetches() async throws {
        let recorder = NestedFetchRecorder()
        let messages = [nestedFetchUser(), nestedFetchMessage(2, .assistant, [.text(ChatTextPart(text: "Done."))])]
        let model = try nestedFetchConversation(messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { model.transcript != nil }
        try await Task.sleep(for: .milliseconds(20))
        #expect(recorder.ids.isEmpty)
        #expect(!model.isReadingLastTurn)
    }

    @Test func aMatchingBashCallIsFetchedOnceAndBecomesAQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let model = try nestedFetchConversation(messages: nestedFetchMessages(), fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult("answer"))])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { nestedFetchQuestionID(model) != nil }
        try await Task.sleep(for: .milliseconds(20))
        #expect(recorder.ids == [2])
        #expect(nestedFetchQuestionID(model) == nestedFetchRequestID)
    }

    @Test func a404StopsReadingWithoutAQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let model = try nestedFetchConversation(messages: nestedFetchMessages(), fetch: { id in
            recorder.record(id)
            throw APIError.http(status: 404, response: nil, body: nil)
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { recorder.ids.count == 1 }
        try await nestedFetchUntil { !model.isReadingLastTurn }
        #expect(model.transcript?.pendingQuestion == nil)
        #expect(!model.isReadingLastTurn)
    }

    @Test func anErrorIsRetriedBeforeTheAnswerArrives() async throws {
        let recorder = NestedFetchRecorder()
        let model = try nestedFetchConversation(messages: nestedFetchMessages(), fetch: { id in
            recorder.record(id)
            if recorder.ids.count == 1 { throw APIError.http(status: 500, response: nil, body: nil) }
            return .init(calls: [nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult("answer"))])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { nestedFetchQuestionID(model) != nil }
        #expect(recorder.ids == [2, 2])
        #expect(nestedFetchQuestionID(model) == nestedFetchRequestID)
    }

    @Test func theNewestMatchingMessageIsReadFirst() async throws {
        let recorder = NestedFetchRecorder()
        let messages = [
            nestedFetchUser(),
            nestedFetchBash(2, callID: "call-bash-2"),
            nestedFetchResult(3, callID: "call-bash-2"),
            nestedFetchBash(4, callID: "call-bash-4"),
            nestedFetchResult(5, callID: "call-bash-4"),
        ]
        let model = try nestedFetchConversation(messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { recorder.ids.count == 2 }
        try await nestedFetchUntil { !model.isReadingLastTurn }
        #expect(recorder.ids == [4, 2])
    }

    @Test func sequentialCallsInOneMessageAreFetchedAgainWhenTheSecondEnds() async throws {
        let secondRequestID = "55555555-5555-4555-8555-555555555555"
        let secondInput = JSONValue.object([
            "questions": .array([.object([
                "header": .string("Store"),
                "question": .string("Which region?"),
                "options": .array([]),
            ])]),
        ])
        let first = nestedFetchCall(providerCallID: "a", input: nestedFetchQuestionInput, result: nestedFetchTextResult("answer"))
        let openSecond = nestedFetchCall(requestID: secondRequestID, providerCallID: "b", state: "started", input: secondInput)
        let completedSecond = nestedFetchCall(
            requestID: secondRequestID, providerCallID: "b", input: secondInput,
            result: nestedFetchTextResult("answer")
        )
        let recorder = NestedFetchRecorder()
        let model = try nestedFetchConversation(messages: [
            nestedFetchUser(), nestedFetchBashPair(), nestedFetchResult(3, callID: "a"),
        ], fetch: { id in
            recorder.record(id)
            if recorder.ids.count == 1 { return .init(calls: [first, openSecond]) }
            return .init(calls: [first, completedSecond])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await nestedFetchUntil { recorder.ids.count == 1 && nestedFetchQuestionID(model) == nestedFetchRequestID }
        #expect(recorder.ids == [2])
        guard case .question(let firstForm)? = model.transcript?.pendingQuestion?.interaction else {
            Issue.record("no first question")
            return
        }
        #expect(firstForm.questions.map(\.question) == ["Which database?"])
        model.store?.batch { $0.upsertDurableMessages([nestedFetchResult(4, callID: "b")]) }
        try await nestedFetchUntil { recorder.ids.count == 2 && nestedFetchQuestionID(model) == secondRequestID }
        #expect(recorder.ids == [2, 2])
        guard case .question(let form)? = model.transcript?.pendingQuestion?.interaction else {
            Issue.record("no second question")
            return
        }
        #expect(form.toolID == secondRequestID)
        #expect(form.cardID == nestedFetchRequestID)
        #expect(form.questions.map(\.question) == ["Which database?", "Which region?"])
        let tools = try #require(model.transcript?.parsedMessages[1].parsed.tools)
        #expect(tools.filter { $0.name == "bash" }.count == 2)
        #expect(tools.filter { $0.name == "ask_user_question" }.count == 2)
        #expect(Set(tools.map(\.id)).count == tools.count)
    }

    @Test func pendingInputReadsANestedQuestion() async throws {
        let chat = try nestedFetchChat()
        let service = nestedFetchService(chat: chat, messages: nestedFetchMessages(), fetch: { _ in
            .init(calls: [nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult("answer"))])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == nestedFetchRequestID)
    }

    @Test func pendingInputReadsANestedPlan() async throws {
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(),
            nestedFetchBash(2, command: "coder tool propose_plan --json '{}'"),
            nestedFetchResult(3),
        ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { _ in
            .init(calls: [nestedFetchCall(
                requestID: nestedFetchPlanRequestID,
                toolID: "builtin:propose_plan",
                input: .object(["path": .string("PLAN.md")]),
                result: nestedFetchTextResult("plan")
            )])
        })
        #expect(try await service.fetchPendingInput() == .plan)
    }

    @Test func pendingInputReadsOlderQuestionsToo() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(),
            nestedFetchBash(2),
            nestedFetchResult(3),
            nestedFetchUser(4),
            nestedFetchMessage(5, .assistant, [.text(ChatTextPart(text: "Done."))]),
        ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [])
        })
        #expect(try await service.fetchPendingInput() == nil)
        #expect(recorder.ids == [2])
    }

    @Test func pendingInputReadsAnOlderAsyncQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3),
            nestedFetchUser(4), nestedFetchMessage(5, .assistant, [.text(ChatTextPart(text: "Done."))]),
        ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(
                input: nestedFetchQuestionInput, result: nestedFetchTextResult(nestedFetchAsyncQuestion)
            )])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == nestedFetchRequestID)
        #expect(asked.isAsync)
        #expect(recorder.ids == [2])
    }

    @Test func pendingInputReadsUserResultAsyncMark() async throws {
        let userResult = try WireJSON.decoder.decode(JSONValue.self, from: Data(nestedFetchAsyncQuestion.utf8))
        let call = nestedFetchCall(
            input: nestedFetchQuestionInput,
            result: nestedFetchTextResult("answer"),
            userResult: userResult
        )
        let chat = try nestedFetchChat()
        let service = nestedFetchService(chat: chat, messages: nestedFetchMessages(), fetch: { _ in
            .init(calls: [call])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.isAsync)
    }

    @Test func voiceReadingReadsUserResultSecretMark() throws {
        let userResult = JSONValue.object([
            "questions": .array([.object([
                "header": .string("Store"),
                "question": .string("Which database?"),
                "secret": .bool(true),
                "options": .array([.object(["label": .string("Postgres"), "description": .string("")])]),
            ])]),
            "async": .bool(true),
        ])
        let call = nestedFetchCall(
            input: nestedFetchQuestionInput,
            result: nestedFetchTextResult("answer"),
            userResult: userResult
        )
        let messages = nestedFetchMessages()
        let reading = voiceTurnReading(parseMessagesWithMergedTools(messages, nestedCalls: [call]))
        #expect(reading.asksForSecret)
    }

    @Test func pendingInputHidesAnAsyncQuestionWithAQueuedAnswer() async throws {
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3),
            nestedFetchUser(4), nestedFetchMessage(5, .assistant, [.text(ChatTextPart(text: "Done."))]),
        ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { _ in
            .init(calls: [nestedFetchCall(
                input: nestedFetchQuestionInput, result: nestedFetchTextResult(nestedFetchAsyncQuestion)
            )])
        })
        let queued = ChatQueuedMessage(
            id: 1, chatID: "c",
            content: [.text(ChatTextPart(text: asyncAnswerPrefix(nestedFetchRequestID) + "Postgres"))],
            busyBehavior: .queue, createdAt: Timestamp(date: Date())
        )
        var page = ChatMessagesResponse(
            messages: Array(messages.reversed()), queuedMessages: [queued], hasMore: false
        )
        #expect(try await service.pendingInput(in: page) == nil)
        page.queuedMessages = []
        guard case .question(let asked)? = try await service.pendingInput(in: page) else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == nestedFetchRequestID)
        #expect(asked.isAsync)
    }

    @Test func aNewerNestedQuestionPreventsAnOlderRequest() async throws {
        let newerRequestID = "66666666-6666-4666-8666-666666666666"
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3),
            nestedFetchUser(4), nestedFetchBash(5, callID: "call-bash-new"),
            nestedFetchResult(6, callID: "call-bash-new"),
        ]
        let newer = nestedFetchCall(
            assistantMessageID: 5, requestID: newerRequestID, providerCallID: "call-bash-new",
            input: nestedFetchQuestionInput, result: nestedFetchTextResult(nestedFetchAsyncQuestion)
        )
        let older = nestedFetchCall(
            input: nestedFetchQuestionInput, result: nestedFetchTextResult(nestedFetchAsyncQuestion)
        )
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: id == 5 ? [newer] : [older])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == newerRequestID)
        #expect(asked.isAsync)
        #expect(recorder.ids == [5])
    }

    @Test func pendingInputBoundsOlderCommandOnlyRequests() async throws {
        var messages = [nestedFetchUser()]
        for index in 0..<7 {
            let callID = "call-\(index)"
            let assistantID = Int64(2 + index * 2)
            messages.append(nestedFetchBash(assistantID, callID: callID))
            messages.append(nestedFetchResult(assistantID + 1, callID: callID))
        }
        messages.append(nestedFetchUser(20))
        messages.append(nestedFetchMessage(21, .assistant, [.text(ChatTextPart(text: "Done."))]))
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [])
        })
        #expect(try await service.fetchPendingInput() == nil)
        #expect(recorder.ids == [14, 12, 10, 8, 6])
    }

    @Test func pendingInputTreatsA403AsNoPendingInput() async throws {
        let chat = try nestedFetchChat()
        let service = nestedFetchService(chat: chat, messages: nestedFetchMessages(), fetch: { _ in
            throw APIError.http(status: 403, response: nil, body: nil)
        })
        #expect(try await service.fetchPendingInput() == nil)
    }

    @Test func pendingInputThrowsA500() async throws {
        let chat = try nestedFetchChat()
        let service = nestedFetchService(chat: chat, messages: nestedFetchMessages(), fetch: { _ in
            throw APIError.http(status: 500, response: nil, body: nil)
        })
        do {
            _ = try await service.fetchPendingInput()
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error.status == 500)
        }
    }
    @Test func pendingInputPrefersANewerNestedAsyncQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [nestedFetchUser()]
            + nestedFetchDirectAsyncQuestion(2)
            + [
                nestedFetchBash(4), nestedFetchResult(5), nestedFetchUser(6),
                nestedFetchMessage(7, .assistant, [.text(ChatTextPart(text: "Done."))]),
            ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(
                assistantMessageID: 4, input: nestedFetchQuestionInput,
                result: nestedFetchTextResult(nestedFetchAsyncQuestion)
            )])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == nestedFetchRequestID)
        #expect(recorder.ids == [4])
    }

    @Test func pendingInputStopsAtANewerDirectAsyncQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3)]
            + nestedFetchDirectAsyncQuestion(4)
            + [
                nestedFetchUser(6),
                nestedFetchMessage(7, .assistant, [.text(ChatTextPart(text: "Done."))]),
            ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(
                input: nestedFetchQuestionInput,
                result: nestedFetchTextResult(nestedFetchAsyncQuestion)
            )])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == "direct")
        #expect(recorder.ids == [])
    }

    @Test func pendingInputSkipsAnErroredNestedQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [
            nestedFetchUser(),
            nestedFetchBash(2, callID: "call-older"), nestedFetchResult(3, callID: "call-older"),
            nestedFetchBash(4, callID: "call-newer"), nestedFetchResult(5, callID: "call-newer"),
            nestedFetchUser(6),
            nestedFetchMessage(7, .assistant, [.text(ChatTextPart(text: "Done."))]),
        ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            let result: ChatNestedCall.Result = id == 4
                ? .init(status: "error", content: [.init(type: "text", json: nil, text: "error")])
                : nestedFetchTextResult(nestedFetchAsyncQuestion)
            return .init(calls: [nestedFetchCall(
                assistantMessageID: id,
                requestID: id == 4 ? "55555555-5555-4555-8555-555555555555" : nestedFetchRequestID,
                providerCallID: id == 4 ? "call-newer" : "call-older",
                input: nestedFetchQuestionInput, result: result
            )])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == nestedFetchRequestID)
        #expect(recorder.ids == [4, 2])
    }

    @Test func pendingInputFindsAnOlderDirectAsyncQuestion() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [nestedFetchUser()]
            + nestedFetchDirectAsyncQuestion(2)
            + [
                nestedFetchBash(4, callID: "call-newer"), nestedFetchResult(5, callID: "call-newer"),
                nestedFetchUser(6),
                nestedFetchMessage(7, .assistant, [.text(ChatTextPart(text: "Done."))]),
            ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(
                assistantMessageID: 4, providerCallID: "call-newer", input: nestedFetchQuestionInput,
                result: .init(status: "error", content: [.init(type: "text", json: nil, text: "error")])
            )])
        })
        guard case .question(let asked)? = try await service.fetchPendingInput() else {
            Issue.record("no question")
            return
        }
        #expect(asked.toolID == "direct")
        #expect(recorder.ids == [4])
    }

    @Test func pendingInputDoesNotReturnAnAsyncQuestionAfterANewerAnswer() async throws {
        let recorder = NestedFetchRecorder()
        let chat = try nestedFetchChat()
        let messages = [nestedFetchUser()]
            + nestedFetchDirectAsyncQuestion(2)
            + [
                nestedFetchBash(4), nestedFetchResult(5), nestedFetchUser(6),
                nestedFetchMessage(7, .assistant, [.text(ChatTextPart(text: "Done."))]),
            ]
        let service = nestedFetchService(chat: chat, messages: messages, fetch: { id in
            recorder.record(id)
            return .init(calls: [nestedFetchCall(
                assistantMessageID: 4, input: nestedFetchQuestionInput,
                result: nestedFetchTextResult("answer")
            )])
        })
        #expect(try await service.fetchPendingInput() == nil)
        #expect(recorder.ids == [4])
    }

    @Test func aNewCallInterruptsTheBackoffAfterThreeFailures() async throws {
        let calls = LockedValue<[(id: Int64, at: Date)]>([])
        let model = try nestedFetchConversation(messages: nestedFetchMessages(), fetch: { id in
            calls.withLock { $0.append((id, Date())) }
            if id == 2 { throw APIError.http(status: 500, response: nil, body: nil) }
            return .init(calls: [])
        })
        let run = Task { await model.run() }
        defer { run.cancel() }
        for _ in 0..<1200 where calls.value.filter({ $0.id == 2 }).count < 3 {
            try await Task.sleep(for: .milliseconds(5))
        }
        let failures = calls.value.filter { $0.id == 2 }
        #expect(failures.count == 3)
        guard failures.count == 3 else { return }
        #expect(failures[1].at.timeIntervalSince(failures[0].at) >= 0.5)
        #expect(failures[2].at.timeIntervalSince(failures[1].at) >= 1.5)
        let store = try #require(model.store)
        store.batch {
            $0.upsertDurableMessages([
                nestedFetchBash(4, callID: "call-bash-4"),
                nestedFetchResult(5, callID: "call-bash-4"),
            ])
        }
        for _ in 0..<1200 where !calls.value.contains(where: { $0.id == 4 }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard let newCall = calls.value.first(where: { $0.id == 4 }) else {
            Issue.record("The new call was not read")
            return
        }
        #expect(newCall.at.timeIntervalSince(failures[2].at) < 2)
    }
}
