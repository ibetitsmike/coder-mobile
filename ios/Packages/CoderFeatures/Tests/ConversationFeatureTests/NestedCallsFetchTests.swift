import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private let nestedFetchRequestID = "33333333-3333-4333-8333-333333333333"
private let nestedFetchPlanRequestID = "44444444-4444-4444-8444-444444444444"
private let nestedFetchBashID = "call-bash"

private let nestedFetchQuestionInput = JSONValue.object([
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

private func nestedFetchResult(_ id: Int64, callID: String = nestedFetchBashID) -> ChatMessage {
    nestedFetchMessage(id, .tool, [.toolResult(ChatToolResultPart(
        toolCallID: callID, toolName: "bash",
        result: .object(["output": .string("bash result")]), isError: false
    ))])
}

private func nestedFetchMessages() -> [ChatMessage] {
    [nestedFetchUser(), nestedFetchBash(2), nestedFetchResult(3)]
}

private func nestedFetchTextResult(_ text: String) -> ChatNestedCall.Result {
    .init(status: "completed", content: [.init(type: "text", json: nil, text: text)])
}

private func nestedFetchCall(
    _ assistantMessageID: Int64 = 2,
    requestID: String = nestedFetchRequestID,
    providerCallID: String = nestedFetchBashID,
    toolID: String = "builtin:ask_user_question",
    input: JSONValue? = nil,
    result: ChatNestedCall.Result? = nil
) -> ChatNestedCall {
    ChatNestedCall(
        key: .init(
            assistantMessageID: assistantMessageID, providerCallID: providerCallID, requestID: requestID
        ),
        toolID: toolID, rewrittenBy: nil, state: "completed", seq: 1, input: input, result: result,
        createdAt: Timestamp(date: Date(timeIntervalSince1970: 200))
    )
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
        #expect(!model.isReadingNestedCalls)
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
        try await nestedFetchUntil { !model.isReadingNestedCalls }
        #expect(model.transcript?.pendingQuestion == nil)
        #expect(!model.isReadingNestedCalls)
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
        try await nestedFetchUntil { !model.isReadingNestedCalls }
        #expect(recorder.ids == [4, 2])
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

    @Test func pendingInputDoesNotReadBeforeTheLastUserMessage() async throws {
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
        #expect(recorder.ids.isEmpty)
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
}
