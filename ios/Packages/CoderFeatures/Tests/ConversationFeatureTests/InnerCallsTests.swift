import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

private struct CardCases: Decodable {
    struct Server: Decodable {
        var id: String
        var slug: String
    }

    struct Case: Decodable {
        struct Expected: Decodable {
            struct Note: Decodable {
                var kind: String
                var text: String?
            }

            var name: String
            var args: JSONValue?
            var result: JSONValue?
            var server: String?
            var failed: Bool
            var running: Bool
            var notes: [Note]
        }

        var name: String
        var call: ChatNestedCall
        var bash: JSONValue
        var expected: Expected
    }

    var servers: [Server]
    var cases: [Case]

    enum CodingKeys: String, CodingKey { case servers = "mcp_servers", cases }

    static func load() throws -> CardCases {
        try WireJSON.decoder.decode(Self.self, from: Data(contentsOf: Fixture.root.appending(path: "chat-nested-calls/cards.json")))
    }

    var slugs: [String: String] { Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0.slug) }) }
}

private func bashTool(_ result: JSONValue = .object(["exit_code": .number(0)])) -> MergedTool {
    MergedTool(
        id: nestedFetchBashID, name: "bash",
        args: .object(["command": .string("x"), "description": .string("x")]), result: result, status: .completed
    )
}

private func note(_ kind: String, _ text: String?) -> InnerNote? {
    switch kind {
    case "canceled": .canceled(text)
    case "denied": .denied(text)
    case "uncertain": .uncertain(text)
    case "dropped": .dropped
    case "input_omitted": .inputOmitted
    case "policy_paths": .policyPaths
    case "policy_input": .policyInput
    case "notice": .notice(text ?? "")
    default: nil
    }
}

private func row(_ number: Int, bash: String = "a", state: String = "completed", seq: Int64 = 2) -> ChatNestedCall {
    ChatNestedCall(
        key: .init(assistantMessageID: 2, providerCallID: bash, requestID: String(format: "00000000-0000-4000-8000-%012d", number)),
        toolID: "builtin:edit_files", rewrittenBy: nil, state: state, seq: seq, input: .object([:]),
        result: state == "completed" ? .init(status: "completed", content: nil) : nil,
        createdAt: Timestamp(date: Date(timeIntervalSince1970: 200))
    )
}

@Suite struct InnerCallsTests {
    @Test func everySharedCaseGivesItsCard() throws {
        let fixture = try CardCases.load()
        #expect(!fixture.cases.isEmpty)
        for item in fixture.cases {
            let card = item.call.innerTool(bash: bashTool(item.bash), slugs: fixture.slugs)
            #expect(card.tool.name == item.expected.name, "\(item.name)")
            #expect(card.tool.args == item.expected.args, "\(item.name)")
            #expect(card.tool.result == item.expected.result, "\(item.name)")
            #expect(card.tool.mcpServerConfigID == item.expected.server, "\(item.name)")
            #expect((card.tool.status == .running) == item.expected.running, "\(item.name)")
            #expect(card.tool.isError == item.expected.failed, "\(item.name)")
            #expect(card.notes == item.expected.notes.map { note($0.kind, $0.text) }, "\(item.name)")
            #expect(presentTool(card.tool) != nil, "\(item.name)")
        }
    }

    @Test func aPolicysChangeNeverReachesTheDiff() throws {
        let fixture = try CardCases.load()
        for name in ["edit_changed_by_policy", "write_changed_by_policy", "edit_running"] {
            let item = try #require(fixture.cases.first { $0.name == name })
            let card = try #require(presentTool(item.call.innerTool(bash: bashTool(), slugs: [:]).tool))
            #expect(!"\(card)".contains("two") && !"\(card)".contains("one"), "\(name)")
            #expect(card.label.contains(name == "write_changed_by_policy" ? "a.txt" : "a.ts"), "\(name)")
        }
    }

    @Test func anErrorTextInBracketsIsAText() {
        func result(_ message: String) -> JSONValue? {
            nestedFetchCall(
                toolID: "builtin:spawn_agent", state: "failed",
                result: .init(status: "failed", content: nil, error: .init(message: message))
            ).innerTool(bash: bashTool(), slugs: [:]).tool.result
        }
        #expect(result("[canceled]") == .object(["error": .string("[canceled]")]))
        #expect(result(#"{"error":"gone"}"#) == .object(["error": .string("gone")]))
    }

    @Test func theReadFollowsEveryPageAndKeepsTheNewestCopy() async throws {
        var pages: [String?] = []
        let read = try await allNestedCalls { page in
            pages.append(page)
            switch page {
            case nil: return .init(calls: [row(1, state: "started", seq: 1), row(2)], nextPage: "p2", cursor: 7)
            case "p2": return .init(calls: [row(1, seq: 3)], nextPage: "p3", cursor: 9)
            default: return .init(calls: [row(3)], nextPage: "")
            }
        }
        #expect(pages == [nil, "p2", "p3"])
        #expect(read.calls.map(\.seq) == [3, 2, 2])
        #expect(read.cursor == 7)
    }

    @Test func pagingEndsAndKeepsWhatItRead() async throws {
        var pages = 0
        let read = try await allNestedCalls { _ in
            pages += 1
            return .init(calls: [row(pages)], nextPage: "p\(pages)")
        }
        #expect(pages == 50)
        #expect(read.calls.count == 50)
    }

    private func tools(_ count: Int, failed: Range<Int> = 0..<0, running: Int? = nil) -> [InnerTool] {
        (0..<count).map { index in
            InnerTool(tool: MergedTool(
                id: "\(index)", name: "edit_files", isError: failed.contains(index),
                status: index == running ? .running : failed.contains(index) ? .error : .completed
            ))
        }
    }

    @Test func upToTwentyCallsAreOpenAndALargerGroupShowsWhatNeedsAttention() {
        #expect(InnerGroup(tools(20), choice: nil, limit: 100).isOpen)
        let closed = InnerGroup(tools(60, failed: 0..<25, running: 50), choice: nil, limit: 100)
        #expect(!closed.isOpen)
        #expect(closed.failures == 25)
        #expect(closed.pinned.map(\.tool.id) == (5..<25).map(String.init) + ["50"])
        let open = InnerGroup(tools(250, failed: 200..<201), choice: true, limit: 100)
        #expect(open.first.count == 100)
        #expect(open.pinned.map(\.tool.id) == ["200"])
        #expect(open.hidden == 149)
        #expect(!InnerGroup(tools(3, failed: 0..<3), choice: nil, limit: 100).isFoldable)
    }

    @Test func aCompletedQuestionStaysOutsideAndAFailedOneIsInTheGroup() {
        var bash = bashTool()
        bash.args = .object(["command": .string("coder tool ask_user_question"), "description": .string("Ask")])
        let result = nestedFetchTextResult("{}")
        #expect(showsOutside(nestedFetchCall(input: nestedFetchQuestionInput, result: result), bash: bash))
        #expect(!showsOutside(nestedFetchCall(state: "denied", input: nestedFetchQuestionInput), bash: bash))
        bash.isError = true
        #expect(!showsOutside(nestedFetchCall(input: nestedFetchQuestionInput, result: result), bash: bash))
    }

    @Test func onlyABashCallInAMessageShowsItsTools() {
        var bash = bashTool()
        #expect(presentTool(bash)?.innerCalls == nil)
        bash.messageID = 2
        #expect(presentTool(bash)?.innerCalls?.messageID == 2)
        #expect(presentTool(bash)?.innerCalls?.hasEnded == true)
        bash.status = .running
        #expect(presentTool(bash)?.innerCalls?.hasEnded == false)
    }
}

@MainActor
@Suite struct InnerCallReaderTests {
    @MainActor
    private final class Server {
        var reads = 0
        var ended: Set<String> = ["a"]
        var answer: () async throws -> [ChatNestedCall] = { [] }
        private(set) lazy var reader = InnerCallReader(
            entries: { [unowned self] in
                let message = ChatMessage(
                    id: 2, chatID: "c", createdAt: Timestamp(date: .now), role: .assistant, content: []
                )
                var entry = ParsedMessageEntry(message: message, parsed: ParsedMessageContent())
                entry.parsed.tools = ended.map { id in
                    var tool = bashTool()
                    tool.id = id
                    return tool
                }
                return [entry]
            },
            fetch: { [unowned self] _ in try await self.fetch() }
        )

        fileprivate func fetch() async throws -> ChatNestedCallSnapshot {
            reads += 1
            return .init(calls: try await answer())
        }

        func open(_ bashID: String) async {
            reader.open(2, bashID: bashID)
            await settle()
        }

        func settle() async { for _ in 0..<50 { await Task.yield() } }

        var journal: InnerCallReader.Journal? { reader.messages[2] }
    }

    @Test func bashCallsOfOneMessageShareAReadUntilALaterOneEnds() async {
        let server = Server()
        await server.open("a")
        await server.open("a")
        #expect(server.reads == 1)
        server.ended = ["a", "b"]
        await server.open("b")
        await server.open("a")
        #expect(server.reads == 2)
    }

    @Test func aCallThatWasStillOpenIsReadAgainWhenItsCardOpensAgain() async {
        let server = Server()
        server.answer = { [row(1, state: "started")] }
        await server.open("a")
        server.answer = { [row(1)] }
        await server.open("a")
        await server.open("a")
        #expect(server.reads == 2)
        #expect(server.journal?.calls.map(\.isRunning) == [false])
    }

    @Test func aBashCallThatEndsDuringAReadGetsItsOwn() async {
        let server = Server()
        let (gate, open) = AsyncStream<Void>.makeStream()
        server.answer = {
            for await _ in gate { break }
            return []
        }
        await server.open("a")
        server.ended = ["a", "b"]
        await server.open("b")
        #expect(server.reads == 1)
        server.answer = { [] }
        open.yield()
        await server.settle()
        #expect(server.reads == 2)
        #expect(server.journal?.isLoading == false)
    }

    @Test func aServerWithoutTheJournalIsAskedOnceForEachVisit() async {
        let server = Server()
        server.answer = { throw APIError.http(status: 404, response: nil, body: nil) }
        await server.open("a")
        await server.open("b")
        #expect(server.reads == 1)
        #expect(server.journal == nil)
        server.reader.nextVisit()
        await server.open("a")
        #expect(server.reads == 2)
    }

    @Test func anotherErrorCanBeTriedAgainAndANewVisitKeepsTheCards() async {
        let server = Server()
        server.answer = { throw URLError(.notConnectedToInternet) }
        await server.open("a")
        #expect(server.journal?.hasFailed == true)
        server.answer = { [row(1)] }
        await server.open("a")
        #expect(server.journal?.hasFailed == false)
        server.reader.nextVisit()
        #expect(server.journal?.calls.count == 1)
        await server.open("a")
        #expect(server.reads == 3)
    }

    @Test func aReadOfTheVisitBeforeChangesNothing() async {
        let server = Server()
        let (gate, open) = AsyncStream<Void>.makeStream()
        server.answer = {
            for await _ in gate { break }
            return [row(1)]
        }
        await server.open("a")
        server.reader.nextVisit()
        open.yield()
        await server.settle()
        #expect(server.journal?.calls.isEmpty == true)
        #expect(server.journal?.isLoading == false)
    }

    @Test func atMostTwoReadsRunAtOnce() async {
        let server = Server()
        let (gate, open) = AsyncStream<Void>.makeStream()
        server.answer = {
            for await _ in gate { break }
            return []
        }
        for id in 2...5 { server.reader.open(Int64(id), bashID: "a") }
        await server.settle()
        #expect(server.reads == 2)
        open.finish()
        await server.settle()
        #expect(server.reads == 4)
    }
}
