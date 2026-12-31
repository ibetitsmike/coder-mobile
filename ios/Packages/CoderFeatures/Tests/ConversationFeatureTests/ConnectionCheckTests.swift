import CoderAPI
import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private struct ConnectionCheckToken: CredentialProvider {
    func accessToken() async throws -> String { "t" }
    func refreshedToken(after failedToken: String) async throws -> String { "t" }
}

private final class ConnectionCheckConnector: WebSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: Bool?
    private let yieldOpen: Bool
    private var connectionCount = 0
    private var openCount = 0
    private var pingCount = 0
    private var pingReports: [@Sendable (Bool) -> Void] = []
    private var current: AsyncThrowingStream<SocketSignal, any Error>.Continuation?

    init(answer: Bool?, yieldOpen: Bool = true) {
        self.answer = answer
        self.yieldOpen = yieldOpen
    }

    var connects: Int { lock.withLock { connectionCount } }
    var opened: Int { lock.withLock { openCount } }
    var pings: Int { lock.withLock { pingCount } }

    func answerPing(_ index: Int, _ alive: Bool) {
        let report = lock.withLock { pingReports[index] }
        report(alive)
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request, outbox: SocketOutbox())
    }

    func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        lock.withLock { connectionCount += 1 }
        outbox.installPing { [self] report in
            lock.withLock {
                pingCount += 1
                pingReports.append(report)
            }
            if let answer { report(answer) }
        }
        return AsyncThrowingStream { continuation in
            lock.withLock { current = continuation }
            if yieldOpen {
                continuation.yield(.open)
                lock.withLock { openCount += 1 }
            }
        }
    }

    func send(_ frame: String) {
        let continuation = lock.withLock { current }
        continuation?.yield(.frame(.text(frame)))
    }
}

private func connectionStatus(_ chatID: String, _ status: ChatStatus) -> String {
    let event = ChatStreamEvent(type: .status, chatID: chatID, status: ChatStreamStatus(status: status))
    return String(decoding: try! WireJSON.encoder.encode([event]), as: UTF8.self)
}

@MainActor
@Suite struct ConnectionCheckTests {
    private func makeModel(
        connector: ConnectionCheckConnector,
        connectionCheckLimit: Duration = .seconds(3)
    ) throws -> (ConversationModel, Task<Void, Never>) {
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let page = try Fixture.page("chat-messages", "no-children")
        let client = APIClient(
            baseURL: URL(string: "https://coder.example.com")!,
            credentials: ConnectionCheckToken()
        )
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { snapshotVersion, trigger in
                    ReconnectingSocket(
                        client: client,
                        makeRequest: { API.streamChat(chatID: chat.id, snapshotVersion: await snapshotVersion()) },
                        trigger: trigger,
                        connector: connector,
                        sleep: { _ in }
                    ).events()
                }
            ),
            cache: QueryCache(),
            registry: ChatStoreRegistry(),
            connectionCheckLimit: connectionCheckLimit
        )
        return (model, Task { await model.run() })
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<600 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    private func firstStatus(
        _ model: ConversationModel,
        _ connector: ConnectionCheckConnector,
        _ status: ChatStatus = .waiting
    ) async throws {
        try await until { connector.opened == 1 }
        connector.send(connectionStatus(model.chatID, status))
        try await until { model.store?.state.chatStatus == status && model.hasCaughtUp }
    }

    @Test func aSocketThatAnswersCatchesUp() async throws {
        let connector = ConnectionCheckConnector(answer: true)
        let (model, run) = try makeModel(connector: connector)
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        #expect(!model.hasCaughtUp)
        #expect(model.isReadingLastTurn)
        try await until { model.hasCaughtUp }
        #expect(connector.connects == 1)
        #expect(connector.pings == 1)
    }

    @Test func aDeadSocketReconnects() async throws {
        let connector = ConnectionCheckConnector(answer: nil)
        let (model, run) = try makeModel(connector: connector, connectionCheckLimit: .milliseconds(50))
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        #expect(!model.hasCaughtUp)
        try await until { connector.opened == 2 }
        #expect(!model.hasCaughtUp)
        connector.send(connectionStatus(model.chatID, .running))
        try await until { model.store?.state.chatStatus == .running && model.hasCaughtUp }
        #expect(connector.connects == 2)
    }

    @Test func aStatusOfTheOldSocketDoesNotCount() async throws {
        let connector = ConnectionCheckConnector(answer: nil)
        let (model, run) = try makeModel(connector: connector, connectionCheckLimit: .seconds(5))
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        try await until { connector.pings == 1 }
        connector.send(connectionStatus(model.chatID, .running))
        try await until { model.store?.state.chatStatus == .running }
        #expect(!model.hasCaughtUp)
        model.setInFront(false)
    }

    @Test func anOldCheckDoesNotAnswerForANewOne() async throws {
        let connector = ConnectionCheckConnector(answer: nil)
        let (model, run) = try makeModel(connector: connector)
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        try await until { connector.pings == 1 }
        model.setInFront(false)
        model.setInFront(true)
        try await until { connector.pings == 2 }
        connector.answerPing(0, true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!model.hasCaughtUp)
        connector.answerPing(1, true)
        try await until { model.hasCaughtUp }
        #expect(connector.connects == 1)
    }

    @Test func aShortLookAwayWithoutConnectionAsksNothing() async throws {
        let connector = ConnectionCheckConnector(answer: true, yieldOpen: false)
        let (model, run) = try makeModel(connector: connector)
        defer { run.cancel() }
        try await until { connector.connects == 1 && model.store != nil }

        model.setInFront(false)
        model.setInFront(true)
        #expect(connector.pings == 0)
    }

    @Test func messagesBehindTheAnswerCountFirst() async throws {
        let connector = ConnectionCheckConnector(answer: nil)
        let (model, run) = try makeModel(connector: connector)
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        try await until { connector.pings == 1 }
        connector.answerPing(0, true)
        for index in 0..<10 {
            let status: ChatStatus = index.isMultiple(of: 2) ? .running : .waiting
            connector.send(connectionStatus(model.chatID, status))
            try await Task.sleep(for: .milliseconds(30))
            #expect(!model.hasCaughtUp)
        }
        try await until { model.hasCaughtUp }
        #expect(model.store?.state.chatStatus == .waiting)
        #expect(connector.connects == 1)
    }

    @Test func aStreamThatNeverRestsCountsAfterAWhile() async throws {
        let connector = ConnectionCheckConnector(answer: nil)
        let (model, run) = try makeModel(connector: connector)
        defer { run.cancel() }
        try await firstStatus(model, connector)

        model.setInFront(false)
        model.setInFront(true)
        try await until { connector.pings == 1 }
        connector.answerPing(0, true)
        let sending = Task {
            var index = 0
            while !Task.isCancelled {
                let status: ChatStatus = index.isMultiple(of: 2) ? .running : .waiting
                connector.send(connectionStatus(model.chatID, status))
                index += 1
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        for _ in 0..<1200 {
            if model.hasCaughtUp { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        sending.cancel()
        #expect(model.hasCaughtUp)
    }
}
