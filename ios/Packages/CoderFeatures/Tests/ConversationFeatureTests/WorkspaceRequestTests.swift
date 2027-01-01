import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private let workspaceJSON = #"{"id":"w","name":"api","owner":"sam","shared":true,"template":"docker","status":"running"}"#
private let requestJSON = #"{"tool_call_id":"ask","workspace":\#(workspaceJSON)}"#

private func rows(tool: String = "request_workspace", outcome: String = "waiting", isError: Bool = false, answered: Bool = false) -> [[String: Any]] {
    let workspace = try! JSONSerialization.jsonObject(with: Data(workspaceJSON.utf8))
    var rows: [[String: Any]] = [
        ["id": 1, "role": "user", "content": [["type": "text", "text": "Use api"]]],
        ["id": 2, "role": "assistant", "content": [[
            "type": "tool-call", "tool_call_id": "ask", "tool_name": tool,
            "args": ["description": "Ask", "command": "coder tool request_workspace --workspace sam/api"],
        ]]],
        ["id": 3, "role": "tool", "content": [[
            "type": "tool-result", "tool_call_id": "ask", "tool_name": tool, "is_error": isError,
            "result": ["workspace": workspace, "outcome": outcome],
        ]]],
    ]
    if answered { rows.append(["id": 4, "role": "user", "content": [["type": "text", "text": "No"]]]) }
    // The server sends the newest first.
    return rows.reversed()
}

private func messages(_ rows: [[String: Any]]) throws -> [ChatMessage] {
    let rows = rows.reversed().map { ["chat_id": "c", "created_at": "2026-11-14T10:00:00Z"].merging($0) { $1 } }
    return try WireJSON.decoder.decode([ChatMessage].self, from: JSONSerialization.data(withJSONObject: Array(rows)))
}

/// Counts the reads and gives each one the next answer, the last one again and again.
private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Result<ChatWorkspaceRequest?, APIError>]
    private var readCount = 0
    private var recorded: [AnswerChatWorkspaceRequest] = []

    init(_ answers: Result<ChatWorkspaceRequest?, APIError>...) { self.answers = answers }

    var reads: Int { lock.withLock { readCount } }
    var sent: [AnswerChatWorkspaceRequest] { lock.withLock { recorded } }

    func read() throws -> ChatWorkspaceRequest? {
        try lock.withLock {
            readCount += 1
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }.get()
    }

    func send(_ answer: AnswerChatWorkspaceRequest) { lock.withLock { recorded.append(answer) } }
}

private func failure(_ status: Int, _ message: String = "No.") -> APIError {
    .http(status: status, response: APIErrorResponse(message: message), body: nil)
}

@MainActor
@Suite("request_workspace")
struct WorkspaceRequestTests {
    private let request = try! decodeWorkspaceRequest(Data(requestJSON.utf8))

    private func fixture(
        _ requests: Requests, chat: [String: Any] = [:], rows: [[String: Any]] = rows(),
        answer: @escaping @Sendable (AnswerChatWorkspaceRequest) async throws -> Void = { _ in }
    ) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(
            chat: ["status": "waiting"].merging(chat) { $1 }, messages: rows,
            getWorkspaceRequest: { try requests.read() },
            answerWorkspaceRequest: { requests.send($0); try await answer($0) }
        )
        fixture.composer.workspaceRequestRetry = .milliseconds(1)
        try await fixture.start()
        try await fixture.until { fixture.conversation.shownTranscript?.rows.isEmpty == false }
        return fixture
    }

    @Test("An empty body means that the chat does not wait")
    func decoding() throws {
        #expect(try decodeWorkspaceRequest(Data()) == nil)
        #expect(request?.toolCallID == "ask")
        let workspace = try #require(request?.workspace)
        #expect([workspace.owner, workspace.name, workspace.template, workspace.status] == ["sam", "api", "docker", "running"])
        #expect(workspace.shared == true)
    }

    @Test("Only a request without an answer waits for the user, in an alert too")
    func waiting() throws {
        func asked(_ rows: [[String: Any]]) throws -> String? { askedForWorkspace(parseMessagesWithMergedTools(try messages(rows))) }
        #expect(try asked(rows()) == "ask")
        #expect(try pendingInput(messages(rows())) == .workspace)
        for other in [rows(outcome: "attached"), rows(isError: true), rows(answered: true), rows(tool: "bash")] {
            #expect(try asked(other) == nil)
            #expect(try pendingInput(messages(other)) == nil)
        }
    }

    @Test("A request through bash comes from the journal and has its own card")
    func throughBash() throws {
        let call = try WireJSON.decoder.decode(ChatNestedCall.self, from: Data("""
        {"key":{"assistant_message_id":2,"provider_call_id":"ask","request_id":"00000000-0000-4000-8000-000000000001"},
        "tool_id":"builtin:request_workspace","state":"completed","seq":1,"input":{},"created_at":"2026-11-14T10:00:00Z",
        "result":{"status":"completed","content":[{"type":"json","json":{"workspace":\(workspaceJSON),"outcome":"waiting"}}]}}
        """.utf8))
        let bash = try messages(rows(tool: "bash"))
        #expect(nestedInputCalls(parseMessagesWithMergedTools(bash)).map(\.messageID) == [2])
        let entries = parseMessagesWithMergedTools(bash, nestedCalls: [call])
        #expect(askedForWorkspace(entries) == call.key.requestID)
        #expect(pendingInput(bash, nestedCalls: [call]) == .workspace)
        let labels = entries[1].parsed.tools.compactMap { presentTool($0)?.label }
        #expect(labels == ["Ask", "Asked to use sam/api"])
    }

    @Test("The call says whether it asked or the server attached the workspace at once")
    func labels() throws {
        func label(_ rows: [[String: Any]]) throws -> String? {
            try parseMessagesWithMergedTools(messages(rows)).flatMap(\.parsed.tools).first.flatMap { presentTool($0)?.label }
        }
        #expect(try label(rows()) == "Asked to use sam/api")
        #expect(try label(rows(outcome: "attached")) == "Now uses sam/api")
        #expect(try label(rows(isError: true))?.contains("sam/api") == false)
    }

    @Test("Voice mode says that the agent asks", arguments: [("waiting", 1), ("attached", 0)])
    func voice(outcome: String, count: Int) throws {
        let reading = voiceTurnReading(parseMessagesWithMergedTools(try messages(rows(outcome: outcome))))
        #expect(reading.utterances.count { $0 == "The agent asks to use an existing workspace for this chat" } == count)
    }

    @Test("The card comes with the request and goes with the answer", arguments: [true, false])
    func answering(approve: Bool) async throws {
        let requests = Requests(.success(request))
        let fixture = try await fixture(requests)
        defer { fixture.stop() }
        let composer = fixture.composer
        #expect(composer.workspaceRequest == nil)
        await composer.observeWorkspaceRequest()
        #expect(composer.workspaceRequest == request)
        #expect(composer.canAnswerWorkspace)
        await composer.answerWorkspaceRequest(approve: approve)
        #expect(requests.sent == [AnswerChatWorkspaceRequest(toolCallID: "ask", approve: approve)])
        #expect(composer.workspaceRequest == nil)
        #expect(composer.notice == nil)
    }

    @Test("A refused answer says why, and the request is read again")
    func refused() async throws {
        let requests = Requests(.success(request), .success(nil))
        let fixture = try await fixture(requests, answer: { _ in throw failure(409, "The chat does not wait for an answer.") })
        defer { fixture.stop() }
        let composer = fixture.composer
        await composer.observeWorkspaceRequest()
        let before = composer.workspaceAsk
        await composer.answerWorkspaceRequest(approve: true)
        #expect(composer.notice?.text == "The chat does not wait for an answer.")
        #expect(composer.workspaceRequest == request)
        #expect(composer.workspaceAsk != before)
        await composer.observeWorkspaceRequest()
        #expect(composer.workspaceRequest == nil)
        #expect(requests.reads == 2)
    }

    @Test("A new answer takes the message of the refused one away, and no other message")
    func refusalGoes() async throws {
        let requests = Requests(.success(request))
        let fixture = try await fixture(requests, answer: { _ in if requests.sent.count < 3 { throw failure(500, "Busy.") } })
        defer { fixture.stop() }
        let composer = fixture.composer
        await composer.observeWorkspaceRequest()
        await composer.answerWorkspaceRequest(approve: true)
        let first = composer.workspaceAsk
        await composer.answerWorkspaceRequest(approve: true)
        #expect(composer.notice?.text == "Busy.")
        #expect(composer.workspaceAsk != first)
        await composer.answerWorkspaceRequest(approve: true)
        #expect(composer.notice == nil)
        #expect(composer.workspaceRequest == nil)

        await composer.observeWorkspaceRequest()
        composer.showNotice("Something else.", style: .error)
        await composer.answerWorkspaceRequest(approve: false)
        #expect(composer.notice?.text == "Something else.")
    }

    @Test("A failed read is tried again, a server without these requests is not asked twice")
    func failedReads() async throws {
        let flaky = Requests(.failure(failure(500)), .failure(failure(502)), .success(request))
        let first = try await fixture(flaky)
        defer { first.stop() }
        await first.composer.observeWorkspaceRequest()
        #expect(first.composer.workspaceRequest == request)
        #expect(flaky.reads == 3)
        for status in [403, 404] {
            let missing = Requests(.failure(failure(status)))
            let fixture = try await fixture(missing)
            defer { fixture.stop() }
            await fixture.composer.observeWorkspaceRequest()
            #expect(fixture.composer.workspaceRequest == nil)
            #expect(missing.reads == 1)
        }
    }

    @Test("Other chats never read a request")
    func otherChats() async throws {
        let requests = Requests(.success(request))
        let others: [(chat: [String: Any], rows: [[String: Any]])] = [
            (["status": "running"], rows()), (["owner_id": "someone"], rows()), (["parent_chat_id": "p"], rows()),
            (["archived": true], rows()), ([:], rows(outcome: "attached")), ([:], rows(answered: true)),
        ]
        for other in others {
            let fixture = try await fixture(requests, chat: other.chat, rows: other.rows)
            defer { fixture.stop() }
            await fixture.composer.observeWorkspaceRequest()
            #expect(fixture.composer.workspaceRequest == nil)
        }
        #expect(requests.reads == 0)
    }

    @Test("An edit of an earlier message would delete the answer, so the buttons are off")
    func historyEdit() async throws {
        let requests = Requests(.success(request))
        let fixture = try await fixture(requests)
        defer { fixture.stop() }
        await fixture.composer.observeWorkspaceRequest()
        fixture.composer.editHistoryMessage(1)
        #expect(!fixture.composer.canAnswerWorkspace)
        await fixture.composer.answerWorkspaceRequest(approve: true)
        #expect(requests.sent.isEmpty)
        fixture.composer.cancelEdit()
        #expect(fixture.composer.canAnswerWorkspace)
    }
}
