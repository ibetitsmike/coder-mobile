import CoderAPI
import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private func call(_ number: Int, _ state: String = "started", seq: Int64 = 1, message: Int64 = 2, bash: String = "a") -> ChatNestedCall {
    ChatNestedCall(
        key: .init(
            assistantMessageID: message, providerCallID: bash,
            requestID: String(format: "00000000-0000-4000-8000-%012d", number)
        ),
        toolID: "builtin:read_file", rewrittenBy: nil, state: state, seq: seq, input: nil, result: nil,
        createdAt: Timestamp(date: Date(timeIntervalSince1970: 200))
    )
}

/// Time that only the test moves.
@MainActor
private final class ManualTime {
    private var now = Duration.zero
    private var sleepers: [UUID: (end: Duration, continuation: CheckedContinuation<Void, any Error>)] = [:]

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else {
                    sleepers[id] = (now + duration, continuation)
                }
            }
        } onCancel: {
            Task { @MainActor in self.sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError()) }
        }
    }

    func advance(_ duration: Duration) async {
        await settle()
        now += duration
        for (id, sleeper) in sleepers where sleeper.end <= now {
            sleepers[id] = nil
            sleeper.continuation.resume()
        }
        await settle()
    }
}

/// Long enough for the work that is ready, also on other threads.
@MainActor
private func settle() async {
    for _ in 0..<5 {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

@MainActor
private final class Connection {
    let cursor: @Sendable () async -> Int64
    let continuation: AsyncStream<RealtimeEvent>.Continuation
    var start: Int64?
    var isOpen = true

    init(_ cursor: @escaping @Sendable () async -> Int64, _ continuation: AsyncStream<RealtimeEvent>.Continuation) {
        self.cursor = cursor
        self.continuation = continuation
    }

    func open() async {
        continuation.yield(.open)
        await settle()
    }

    func drop() async {
        continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: .now)))
        await settle()
    }

    func refuse(_ status: Int) async {
        continuation.yield(.closed(SocketClosed(httpStatus: status)))
        continuation.finish()
        await settle()
    }

    func send(_ cursor: Int64, _ call: ChatNestedCall?) async {
        let call = call.map { String(decoding: try! WireJSON.encoder.encode($0), as: UTF8.self) } ?? "{}"
        continuation.yield(.frame(.text(#"{"cursor":\#(cursor),"event":{},"call":\#(call)}"#)))
        await settle()
    }
}

@MainActor
private final class Server {
    let time = ManualTime()
    var hasEnded = false
    var reads: [Int64] = []
    var answer: (Int64) async throws -> ChatNestedCallSnapshot = { _ in .init(calls: [], cursor: 10) }
    var connections: [Connection] = []
    var visit: Task<Void, Never>?
    private(set) lazy var reader = InnerCallReader(
        entries: { [unowned self] in
            let message = ChatMessage(id: 2, chatID: "c", createdAt: Timestamp(date: .now), role: .assistant, content: [])
            var entry = ParsedMessageEntry(message: message, parsed: ParsedMessageContent())
            entry.parsed.tools = [MergedTool(
                id: "a", name: "bash", args: .object(["command": .string("x"), "description": .string("x")]),
                result: hasEnded ? .object(["exit_code": .number(0)]) : nil, status: hasEnded ? .completed : .running
            )]
            return [entry]
        },
        fetch: { [unowned self] in try await self.read($0) },
        sleep: { [time] in try await time.sleep($0) }
    )

    var open: Int { connections.count(where: \.isOpen) }
    var calls: [ChatNestedCall] { reader.messages[2]?.calls ?? [] }

    private func read(_ id: Int64) async throws -> ChatNestedCallSnapshot {
        reads.append(id)
        return try await answer(id)
    }

    func start() async {
        visit = Task { [reader] in
            await reader.observe { cursor in
                let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
                Task { @MainActor in
                    let connection = Connection(cursor, continuation)
                    self.connections.append(connection)
                    continuation.onTermination = { _ in Task { @MainActor in connection.isOpen = false } }
                    connection.start = await cursor()
                }
                return stream
            }
        }
        await settle()
    }

    func leave() async {
        visit?.cancel()
        await visit?.value
        await settle()
    }

    func card(_ message: Int64 = 2) async -> Task<Void, Never> {
        let card = Task { await reader.follow(message) }
        await settle()
        return card
    }

    func close(_ card: Task<Void, Never>) async {
        card.cancel()
        await settle()
    }

    /// What the card of a command that ended does.
    func openEnded() async {
        hasEnded = true
        if !reader.isLive(2) { reader.open(2, bashID: "a") }
        await settle()
    }
}

@MainActor
@Suite struct InnerCallWatchTests {
    private func server(_ test: (Server) async throws -> Void) async throws {
        let server = Server()
        await server.start()
        try await test(server)
        await server.leave()
        #expect(server.open == 0)
        #expect(!server.reader.isLive(2))
    }

    @Test func noCardThatRunsMeansNoReadAndNoWatch() async throws {
        try await server { server in
            await server.time.advance(.seconds(60))
            #expect(server.reads.isEmpty && server.connections.isEmpty)
        }
    }

    @Test func openCardsShareOneWatchThatStartsAtTheOldestRead() async throws {
        try await server { server in
            let (first, openFirst) = AsyncStream<Void>.makeStream()
            let (second, openSecond) = AsyncStream<Void>.makeStream()
            server.answer = { id in
                for await _ in id == 4 ? second : first { break }
                return .init(calls: [], cursor: id == 4 ? 7 : 10)
            }
            _ = await server.card()
            _ = await server.card(4)
            await server.close(await server.card(4))
            openFirst.yield()
            await settle()
            #expect(server.connections.isEmpty)
            openSecond.yield()
            await settle()
            #expect(server.reads == [2, 4])
            #expect(server.connections.map(\.start) == [7])
        }
    }

    @Test func aCardThatJoinsLosesNothingDuringItsRead() async throws {
        try await server { server in
            _ = await server.card()
            let connection = try #require(server.connections.first)
            await connection.open()
            let (gate, open) = AsyncStream<Void>.makeStream()
            server.answer = { _ in
                for await _ in gate { break }
                return .init(calls: [call(1, message: 4)], cursor: 11)
            }
            _ = await server.card(4)
            await connection.send(12, call(1, "completed", seq: 2, message: 4))
            await connection.send(13, call(2, message: 4))
            open.yield()
            await server.time.advance(.milliseconds(300))
            #expect(server.reader.messages[4]?.calls.map(\.state) == ["completed", "started"])
            #expect(server.reader.isLive(4))
            #expect(server.connections.count == 1)
        }
    }

    @Test func aConnectionGoesOnAfterTheLastEventAndARepeatedOneCountsOnce() async throws {
        try await server { server in
            _ = await server.card()
            let connection = try #require(server.connections.first)
            await connection.open()
            await connection.send(11, nil)
            await connection.send(12, call(1, "completed", seq: 2))
            await connection.drop()
            #expect(await connection.cursor() == 12)
            await connection.open()
            await connection.send(12, call(1))
            await connection.send(13, call(2))
            await server.time.advance(.seconds(1))
            #expect(server.calls.map(\.state) == ["completed", "started"])
            #expect(server.reads == [2])
        }
    }

    @Test func aBurstIsDrawnOnceForEachQuarterSecond() async throws {
        try await server { server in
            _ = await server.card()
            let connection = try #require(server.connections.first)
            await connection.open()
            for number in 0..<20 { await connection.send(Int64(11 + number), call(number)) }
            #expect(server.calls.count == 1)
            await server.time.advance(.milliseconds(250))
            #expect(server.calls.count == 20)
        }
    }

    @Test func theWatchStaysFiveSecondsAndItsCallsAreNotReadAgain() async throws {
        try await server { server in
            let card = await server.card()
            let connection = try #require(server.connections.first)
            await connection.open()
            server.hasEnded = true
            await server.close(card)
            await server.openEnded()
            await server.time.advance(.seconds(4))
            await connection.send(11, call(1, "completed"))
            #expect(server.open == 1)
            await server.time.advance(.seconds(1))
            #expect(server.open == 0)
            await server.openEnded()
            #expect(server.calls.map(\.state) == ["completed"])
            #expect(server.reads == [2])
        }
    }

    @Test func aCardThatOpensInTheFiveSecondsKeepsTheWatch() async throws {
        try await server { server in
            let card = await server.card()
            await server.connections.first?.open()
            await server.close(card)
            await server.time.advance(.seconds(3))
            _ = await server.card()
            await server.time.advance(.seconds(60))
            #expect(server.open == 1)
            #expect(server.connections.count == 1)
        }
    }

    @Test func aCardThatClosedBeforeTheEndIsReadWhenItOpensAgain() async throws {
        try await server { server in
            let card = await server.card()
            await server.connections.first?.open()
            await server.close(card)
            await server.time.advance(.seconds(5))
            await server.openEnded()
            #expect(server.reads == [2, 2])
        }
    }

    @Test(arguments: [false, true])
    func afterALostConnectionTheEndIsReadOnce(inTheFiveSeconds: Bool) async throws {
        try await server { server in
            let card = await server.card()
            let connection = try #require(server.connections.first)
            await connection.open()
            await connection.send(11, call(1))
            if !inTheFiveSeconds { await connection.drop() }
            server.hasEnded = true
            await server.close(card)
            if inTheFiveSeconds { await connection.drop() }
            #expect(server.open == 0)
            server.answer = { _ in .init(calls: [call(1, "completed", seq: 2)], cursor: 12) }
            await server.openEnded()
            await server.openEnded()
            #expect(server.reads == [2, 2])
            #expect(server.calls.map(\.isRunning) == [false])
        }
    }

    @Test func aCursorThatTheServerRefusesGetsOneNewRead() async throws {
        try await server { server in
            _ = await server.card()
            server.answer = { _ in .init(calls: [], cursor: 3) }
            await server.connections.first?.refuse(400)
            #expect(server.connections.map(\.start) == [10, 3])
            await server.connections.last?.refuse(400)
            await server.time.advance(.seconds(60))
            #expect(server.reads == [2, 2])
            #expect(server.connections.count == 2)
            await server.openEnded()
            #expect(server.reads == [2, 2, 2])
        }
    }

    @Test func aServerWithoutTheWatchIsAskedOnceAndTheEndIsRead() async throws {
        try await server { server in
            _ = await server.card()
            await server.connections.first?.refuse(404)
            await server.time.advance(.seconds(60))
            #expect(server.reads == [2])
            #expect(server.connections.count == 1)
            #expect(server.reader.messages[2]?.hasFailed == false)
            await server.openEnded()
            #expect(server.reads == [2, 2])
        }
    }

    @Test func noRightToReadIsSilentAndOpensNoWatch() async throws {
        try await server { server in
            server.answer = { _ in throw APIError.http(status: 403, response: nil, body: nil) }
            _ = await server.card()
            await server.time.advance(.seconds(60))
            #expect(server.reads == [2])
            #expect(server.connections.isEmpty)
            #expect(server.reader.messages[2] == nil)
        }
    }

    @Test func aFailedReadWaitsForTryAgain() async throws {
        try await server { server in
            server.answer = { _ in throw URLError(.notConnectedToInternet) }
            _ = await server.card()
            await server.time.advance(.seconds(60))
            #expect(server.reads == [2])
            #expect(server.reader.messages[2]?.hasFailed == true)
            server.answer = { _ in .init(calls: [], cursor: 10) }
            server.reader.retry(2)
            await settle()
            #expect(server.open == 1)
        }
    }

    @Test(arguments: [false, true])
    func theBackgroundAndTheLockCloseTheWatchAtOnce(locks: Bool) async throws {
        try await server { server in
            _ = await server.card()
            await server.connections.first?.open()
            if locks { server.reader.isLocked = true } else { server.reader.isInFront = false }
            await settle()
            #expect(server.open == 0)
            await server.time.advance(.seconds(60))
            #expect(server.reads == [2])
            #expect(server.connections.count == 1)
            server.reader.isLocked = false
            server.reader.isInFront = true
            await settle()
            #expect(server.reads == [2, 2])
            #expect(server.open == 1)
        }
    }

    @Test func theEndOfAVisitClosesTheWatchAndTheNextOneReadsAgain() async throws {
        try await server { server in
            _ = await server.card()
            await server.connections.first?.open()
            await server.leave()
            #expect(server.open == 0)
            #expect(!server.reader.isLive(2))
            server.reader.nextVisit()
            await server.start()
            #expect(server.reads == [2, 2])
            #expect(server.reader.isLive(2))
            #expect(server.open == 1)
        }
    }

    @Test func anEventWithACallThatTheAppCannotReadStillMovesTheCursor() throws {
        let event = try WireJSON.decoder.decode(ChatNestedCallEvent.self, from: Data(#"{"cursor":12,"call":{"key":1}}"#.utf8))
        #expect(event == ChatNestedCallEvent(cursor: 12, call: nil))
    }

    @Test func onlyAnAnswerThatStaysTheSameEndsTheWatch() {
        #expect([400, 403, 404, 410].allSatisfy { ConversationService.rejectsWatch(SocketClosed(httpStatus: $0)) })
        #expect(![401, 408, 429, 500, 503].contains { ConversationService.rejectsWatch(SocketClosed(httpStatus: $0)) })
        #expect(!ConversationService.rejectsWatch(SocketClosed(closeCode: 1001)))
    }

    @Test func theModelWatchesOnlyDuringItsVisit() async throws {
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let page = ChatMessagesResponse(messages: nestedFetchMessages().reversed(), queuedMessages: [], hasMore: false)
        let (ends, ended) = AsyncStream<Void>.makeStream()
        let (starts, started) = AsyncStream<Int64>.makeStream()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat }, fetchMessages: { _, _, _ in page }, streamEvents: { _, _ in AsyncStream { _ in } },
                fetchNestedCalls: { _ in .init(calls: [], cursor: 5) },
                watchNestedCalls: { cursor in
                    AsyncStream { continuation in
                        continuation.onTermination = { _ in ended.yield() }
                        Task { started.yield(await cursor()) }
                    }
                }
            ),
            cache: QueryCache(), registry: ChatStoreRegistry()
        )
        let visit = Task { await model.run() }
        let card = Task { await model.innerCalls?.follow(2) }
        defer { card.cancel() }
        for await cursor in starts {
            #expect(cursor == 5)
            break
        }
        visit.cancel()
        for await _ in ends { break }
        await visit.value
        #expect(model.innerCalls?.isLive(2) == false)
    }
}
