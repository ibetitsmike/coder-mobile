import CoderAPI
import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private struct FixedToken: CredentialProvider {
    func accessToken() async throws -> String { "t" }
    func refreshedToken(after failedToken: String) async throws -> String { "t" }
}

/// Opens every connection, sends `frames(attempt)` back to back and keeps
/// it open, as a server does between batches.
private final class StayOpenConnector: WebSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var open = 0
    private let frames: @Sendable (Int) -> [String]

    init(frames: @escaping @Sendable (Int) -> [String]) { self.frames = frames }

    var requests: [URLRequest] { lock.withLock { recorded } }
    var liveConnections: Int { lock.withLock { open } }

    var handshakeVersions: [String?] {
        requests.map { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "snapshot_version" }?.value
        }
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        let attempt = lock.withLock { () -> Int in
            recorded.append(request)
            open += 1
            return recorded.count - 1
        }
        let frames = frames(attempt)
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in self.lock.withLock { self.open -= 1 } }
            continuation.yield(.open)
            for frame in frames { continuation.yield(.frame(.text(frame))) }
        }
    }
}

private func queueUpdate(chatID: String, version: Int) -> String {
    #"[{"type":"queue_update","chat_id":"\#(chatID)","queued_messages":[],"snapshot_version":\#(version)}]"#
}

/// Frames after one that does not decode, the stream's stop after the same
/// update keeps failing, and the store registry across overlapping visits.
@MainActor
@Suite struct StreamResumeTests {
    private let cache = QueryCache()

    private func chat() throws -> Chat {
        try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
    }

    /// A visit whose stream is the real `ReconnectingSocket` over `connector`.
    private func visit(_ connector: StayOpenConnector) throws -> (ConversationModel, Task<Void, Never>) {
        let chat = try chat()
        let page = try Fixture.page("chat-messages", "no-children")
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken())
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { snapshotVersion, trigger in
                    let socket = ReconnectingSocket(
                        client: client,
                        makeRequest: { API.streamChat(chatID: chat.id, snapshotVersion: await snapshotVersion()) },
                        trigger: trigger,
                        connector: connector,
                        sleep: { _ in }
                    ).events()
                    // Decoding a large message takes the main actor a moment,
                    // while the socket keeps reading the frames after it.
                    return AsyncStream { continuation in
                        let relay = Task {
                            for await event in socket {
                                if case .frame(.text("{not json")) = event { try? await Task.sleep(for: .milliseconds(20)) }
                                continuation.yield(event)
                            }
                            continuation.finish()
                        }
                        continuation.onTermination = { _ in relay.cancel() }
                    }
                }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, Task { await model.run() })
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test func aFrameAfterOneThatDoesNotDecodeWaitsForTheReopen() throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        let before = replay.store.state.syncedSnapshotVersion
        var reconnects = 0
        replay.controller.requestReconnect = { reconnects += 1 }
        replay.feed(json: "{not json")
        replay.feed(json: queueUpdate(chatID: fixtureChatID, version: before + 10))
        #expect(reconnects == 1)
        #expect(replay.store.state.syncedSnapshotVersion == before)
        replay.controller.handleOpen()
        replay.feed(json: queueUpdate(chatID: fixtureChatID, version: before + 10))
        #expect(replay.store.state.syncedSnapshotVersion == before + 10)
    }

    @Test func theReconnectAfterAFrameThatDoesNotDecodeResumesFromItsVersion() async throws {
        let chatID = try chat().id
        let connector = StayOpenConnector { attempt in
            attempt == 0 ? ["{not json", queueUpdate(chatID: chatID, version: 1_000_000)] : []
        }
        let (model, run) = try visit(connector)
        defer { run.cancel() }
        try await until { connector.requests.count == 2 }
        let first = try #require(connector.handshakeVersions.first)
        #expect(connector.handshakeVersions == [first, first])
        #expect(model.store?.state.syncedSnapshotVersion == Int(first ?? ""))
    }

    @Test func theSameUpdateFailingThreeTimesStopsTheStreamUntilRetry() throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        var reconnects = 0
        var stops = 0
        replay.controller.requestReconnect = { reconnects += 1 }
        replay.controller.requestStop = { stops += 1 }
        for _ in 0..<3 {
            replay.controller.handleOpen()
            replay.feed(json: "{not json")
        }
        #expect(reconnects == 2)
        #expect(stops == 1)
        let failure = try #require(replay.store.state.streamFailure)
        #expect(replay.store.state.shownError == failure)
        #expect(replay.transcript.isStreamStopped)

        // Retry reopens once; the same failure stops it again.
        replay.controller.handleOpen()
        #expect(replay.store.state.streamFailure == nil)
        replay.feed(json: "{not json")
        #expect(reconnects == 2)
        #expect(stops == 2)
    }

    @Test func aFailureAtANewerVersionCountsFromOne() throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        let before = replay.store.state.syncedSnapshotVersion
        var reconnects = 0
        var stops = 0
        replay.controller.requestReconnect = { reconnects += 1 }
        replay.controller.requestStop = { stops += 1 }
        for _ in 0..<2 {
            replay.controller.handleOpen()
            replay.feed(json: "{not json")
        }
        replay.controller.handleOpen()
        replay.feed(json: queueUpdate(chatID: fixtureChatID, version: before + 10))
        replay.feed(json: "{not json")
        #expect(reconnects == 3)
        #expect(stops == 0)
    }

    @Test func aStoppedStreamClosesItsSocketAndRetryConnectsOnceMore() async throws {
        let connector = StayOpenConnector { _ in ["{not json"] }
        let (model, run) = try visit(connector)
        defer { run.cancel() }
        try await until { model.isStreamStopped }
        try await until { connector.liveConnections == 0 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(connector.requests.count == 3)
        #expect(model.store?.state.streamFailure != nil)

        model.retryStream()
        try await until { connector.requests.count == 4 && model.isStreamStopped }
        try await until { connector.liveConnections == 0 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(connector.requests.count == 4)
    }

    /// Visit 1 is left during its page fetch, which ignores the cancel (a
    /// token refresh); visit 2 opens and loads first.
    @Test func aVisitLeftDuringItsFetchAdoptsTheNewerVisitsStore() async throws {
        let chat = try chat()
        let page = try Fixture.page("chat-messages", "no-children")
        let gates = SendGates()
        let registry = ChatStoreRegistry(retention: 0, now: { Date(timeIntervalSince1970: 1_000_000) })
        func visit() -> (ConversationModel, Task<Void, Never>) {
            let model = ConversationModel(
                chatID: chat.id,
                service: ConversationService(
                    getChat: { chat },
                    fetchMessages: { beforeID, _, _ in
                        // Only the newest page waits; the fill fetches end at once.
                        guard beforeID == nil else { return ChatMessagesResponse(messages: [], queuedMessages: [], hasMore: false) }
                        _ = await gates.wait()
                        return page
                    },
                    streamEvents: { _, _ in AsyncStream { _ in } }
                ),
                cache: cache,
                registry: registry
            )
            return (model, Task { await model.run() })
        }
        let (_, first) = visit()
        try await until { gates.waiting == 1 }
        first.cancel()
        let (second, secondRun) = visit()
        defer { secondRun.cancel() }
        try await until { gates.waiting == 2 }
        gates.open(1, true)
        try await until { second.store != nil }
        gates.open(0, true)
        await first.value
        let kept = registry.acquire(chat.id)
        #expect(kept != nil)
        #expect(kept === second.store)
    }
}
