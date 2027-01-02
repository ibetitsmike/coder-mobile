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

private struct PageFetchFailure: Error {}

private final class PageFetchScript: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private let pages: [ChatMessagesResponse]
    private let failingCalls: Set<Int>

    init(pages: [ChatMessagesResponse], failingCalls: Set<Int> = []) {
        self.pages = pages
        self.failingCalls = failingCalls
    }

    var count: Int { lock.withLock { calls } }

    func fetch() throws -> ChatMessagesResponse {
        let call = lock.withLock { () -> Int in
            defer { calls += 1 }
            return calls
        }
        guard call < pages.count, !failingCalls.contains(call) else { throw PageFetchFailure() }
        return pages[call]
    }
}

/// Opens connections unless `reject(attempt)` supplies a handshake close.
/// Accepted connections send `frames(attempt)` back to back and stay open
/// unless `drop(attempt)` is true.
private final class StayOpenConnector: WebSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var open = 0
    private let frames: @Sendable (Int) -> [String]
    private let reject: @Sendable (Int) -> SocketClosed?
    private let drop: @Sendable (Int) -> Bool

    init(
        frames: @escaping @Sendable (Int) -> [String],
        reject: @escaping @Sendable (Int) -> SocketClosed? = { _ in nil },
        drop: @escaping @Sendable (Int) -> Bool = { _ in false }
    ) {
        self.frames = frames
        self.reject = reject
        self.drop = drop
    }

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
            return recorded.count - 1
        }
        if let closed = reject(attempt) {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: closed)
            }
        }
        lock.withLock { open += 1 }
        let frames = frames(attempt)
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in self.lock.withLock { self.open -= 1 } }
            continuation.yield(.open)
            for frame in frames { continuation.yield(.frame(.text(frame))) }
            if drop(attempt) { continuation.finish() }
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

    private func makePage(chatID: String, version: Int, ids: [Int64]) -> ChatMessagesResponse {
        let messages = ids.map {
            ChatMessage(
                id: $0,
                chatID: chatID,
                createdAt: Timestamp(date: Date(timeIntervalSince1970: 1)),
                role: .user
            )
        }
        return ChatMessagesResponse(
            messages: messages,
            queuedMessages: [],
            hasMore: false,
            snapshotVersion: version
        )
    }

    private func sendAction(chatID: String, text: String) -> PendingAction {
        .send(
            chatID: chatID,
            content: [.text(ChatTextPart(text: text))],
            modelConfigID: nil,
            busyBehavior: .queue
        )
    }

    /// A visit whose stream is the real `ReconnectingSocket` over `connector`.
    private func visit(
        _ connector: StayOpenConnector,
        fetch: ChatMessagesFetch? = nil
    ) throws -> (ConversationModel, Task<Void, Never>) {
        let chat = try chat()
        let page = try Fixture.page("chat-messages", "no-children")
        let fetchMessages: ChatMessagesFetch = fetch ?? { _, _, _ in page }
        let client = APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken())
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: fetchMessages,
                streamEvents: { snapshotVersion, trigger in
                    let socket = ReconnectingSocket(
                        client: client,
                        makeRequest: { API.streamChat(chatID: chat.id, snapshotVersion: await snapshotVersion()) },
                        trigger: trigger,
                        stopsOn: ConversationService.rejectsResume,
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

    @Test func aCoveredChatHasNoStreamAndResumesWhereItWas() async throws {
        let chatID = try chat().id
        let page = makePage(chatID: chatID, version: 100, ids: [100, 101])
        let fetches = PageFetchScript(pages: [page])
        let connector = StayOpenConnector { attempt in [queueUpdate(chatID: chatID, version: 200 + attempt)] }
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }
        var opens: [Bool] = []
        model.onStreamConnection = { opens.append($0) }
        try await until { model.store?.state.syncedSnapshotVersion == 200 }

        model.isOnScreen = false
        try await until { connector.liveConnections == 0 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(connector.requests.count == 1)
        #expect(opens.last == false)

        model.isOnScreen = true
        try await until { model.store?.state.syncedSnapshotVersion == 201 }
        #expect(connector.handshakeVersions == ["100", "200"])
        #expect(connector.liveConnections == 1)
        #expect(fetches.count == 1)
        #expect(model.store?.state.orderedMessageIDs == [100, 101])
    }

    @Test func aChatThatIsCoveredWhileItLoadsOpensNoStream() async throws {
        let connector = StayOpenConnector { _ in [] }
        let (model, run) = try visit(connector)
        defer { run.cancel() }
        model.isOnScreen = false
        try await until { model.store != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(connector.requests.isEmpty)
        model.isOnScreen = true
        try await until { connector.liveConnections == 1 }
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

    @Test func aRejectedFirstHandshakeReloadsHistoryAndResumesAtItsVersion() async throws {
        let chatID = try chat().id
        let initial = makePage(chatID: chatID, version: 100, ids: [100, 101])
        let restored = makePage(chatID: chatID, version: 20, ids: [2, 3])
        let initialVersion = try #require(initial.snapshotVersion)
        let restoredVersion = try #require(restored.snapshotVersion)
        let fetches = PageFetchScript(pages: [initial, restored])
        let connector = StayOpenConnector(
            frames: { _ in [] },
            reject: { attempt in attempt == 0 ? SocketClosed(httpStatus: 400) : nil }
        )
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }

        try await until {
            connector.requests.count == 2 && model.store?.state.syncedSnapshotVersion == restoredVersion
        }
        #expect(fetches.count == 2)
        #expect(connector.handshakeVersions == [String(initialVersion), String(restoredVersion)])
        #expect(model.store?.state.orderedMessageIDs == restored.messages.map(\.id))
        #expect(model.store?.state.streamFailure == nil)
        #expect(!model.isStreamStopped)
    }

    @Test func twoRejectedHandshakesStopUntilRetry() async throws {
        let chatID = try chat().id
        let initial = makePage(chatID: chatID, version: 100, ids: [100])
        let restored = makePage(chatID: chatID, version: 20, ids: [2])
        let initialVersion = try #require(initial.snapshotVersion)
        let restoredVersion = try #require(restored.snapshotVersion)
        let fetches = PageFetchScript(pages: [initial, restored])
        let connector = StayOpenConnector(
            frames: { _ in [] },
            reject: { attempt in attempt < 2 ? SocketClosed(httpStatus: 400) : nil }
        )
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }

        try await until {
            model.isStreamStopped && fetches.count == 2 && connector.requests.count == 2
        }
        #expect(connector.handshakeVersions == [String(initialVersion), String(restoredVersion)])
        #expect(model.store?.state.streamFailure?.message == L10n.string("conversation.stream.rejected"))

        model.retryStream()
        try await until {
            connector.requests.count == 3 && model.store?.state.streamFailure == nil
        }
        #expect(fetches.count == 2)
        #expect(connector.handshakeVersions == [String(initialVersion), String(restoredVersion), String(restoredVersion)])
        #expect(!model.isStreamStopped)
    }

    @Test func aRetryFromTheOldSocketDoesNotHideARejectedResume() async throws {
        let chatID = try chat().id
        let initial = makePage(chatID: chatID, version: 100, ids: [100])
        let restored = makePage(chatID: chatID, version: 20, ids: [2])
        let fetches = PageFetchScript(pages: [initial, restored])
        let retry = #"[{"type":"retry","chat_id":"\#(chatID)","retry":{"attempt":2,"delay_ms":4000,"error":"Rate limited","kind":"rate_limit","provider":"openai","retrying_at":"2026-02-01T20:33:00.001233Z"}}]"#
        let connector = StayOpenConnector(
            frames: { attempt in attempt == 0 ? [retry] : [] },
            reject: { attempt in attempt > 0 ? SocketClosed(httpStatus: 400) : nil },
            drop: { attempt in attempt == 0 }
        )
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }

        try await until {
            model.isStreamStopped && fetches.count == 2 && connector.requests.count == 3
        }
        let state = try #require(model.store?.state)
        let failure = try #require(state.streamFailure)
        #expect(failure.message == L10n.string("conversation.stream.rejected"))
        #expect(state.retryState == nil)
        let transcript = try #require(model.transcript)
        #expect(transcript.liveStatus.phase == .failed(failure))
        #expect(transcript.isStreamStopped)
    }

    @Test func aFailedReloadStopsAndRetryReopens() async throws {
        let chatID = try chat().id
        let initial = makePage(chatID: chatID, version: 100, ids: [100])
        let restored = makePage(chatID: chatID, version: 20, ids: [2])
        let fetches = PageFetchScript(pages: [initial, restored], failingCalls: [1])
        let connector = StayOpenConnector(
            frames: { _ in [] },
            reject: { attempt in attempt == 0 ? SocketClosed(httpStatus: 400) : nil }
        )
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }

        try await until {
            model.isStreamStopped && fetches.count == 2 && connector.requests.count == 1
        }
        #expect(model.store?.state.streamFailure?.message == L10n.string("conversation.stream.rejected"))
        #expect(model.store?.state.orderedMessageIDs == initial.messages.map(\.id))

        model.retryStream()
        try await until {
            connector.requests.count == 2 && model.store?.state.streamFailure == nil
        }
        #expect(fetches.count == 2)
        #expect(!model.isStreamStopped)
    }

    @Test func aRejectionAfterAnOpenReloadsAgain() async throws {
        let chatID = try chat().id
        let initial = makePage(chatID: chatID, version: 100, ids: [100])
        let firstReload = makePage(chatID: chatID, version: 50, ids: [5])
        let secondReload = makePage(chatID: chatID, version: 10, ids: [1])
        let initialVersion = try #require(initial.snapshotVersion)
        let firstVersion = try #require(firstReload.snapshotVersion)
        let secondVersion = try #require(secondReload.snapshotVersion)
        let fetches = PageFetchScript(pages: [initial, firstReload, secondReload])
        let connector = StayOpenConnector(
            frames: { attempt in attempt == 1 ? ["{not json"] : [] },
            reject: { attempt in
                (attempt == 0 || attempt == 2) ? SocketClosed(httpStatus: 400) : nil
            }
        )
        let (model, run) = try visit(connector, fetch: { _, _, _ in try fetches.fetch() })
        defer { run.cancel() }

        try await until {
            connector.requests.count == 4 && model.store?.state.syncedSnapshotVersion == secondVersion
        }
        #expect(fetches.count == 3)
        #expect(connector.handshakeVersions == [
            String(initialVersion), String(firstVersion), String(firstVersion), String(secondVersion)
        ])
        #expect(model.store?.state.orderedMessageIDs == secondReload.messages.map(\.id))
        #expect(model.store?.state.streamFailure == nil)
        #expect(!model.isStreamStopped)
    }

    @Test func replacingHistoryDropsOldMessagesAndAcceptedSends() {
        let chatID = fixtureChatID
        var oldPage = makePage(chatID: chatID, version: 100, ids: [90, 91])
        oldPage.queuedMessages = [
            ChatQueuedMessage(
                id: 500,
                chatID: chatID,
                content: [.text(ChatTextPart(text: "queued"))],
                busyBehavior: .queue,
                createdAt: Timestamp(date: Date(timeIntervalSince1970: 1))
            )
        ]
        let newPage = makePage(chatID: chatID, version: 2, ids: [1])
        var state = ChatStoreState()
        state.seed(oldPage)
        _ = state.beginPendingAction(
            .edit(editedMessageID: 90, content: [.text(ChatTextPart(text: "edited"))])
        )
        _ = state.beginPendingAction(.deleteQueued(queuedMessageID: 500))
        let waiting = state.beginPendingAction(sendAction(chatID: chatID, text: "waiting"))
        let replied = state.beginPendingAction(sendAction(chatID: chatID, text: "replied"))
        state.acceptPendingSend(
            actionID: replied,
            reply: CreateChatMessageResponse(queuedMessageID: 999)
        )
        state.streamState = StreamState()

        state.replaceHistory(with: newPage)

        #expect(state.syncedSnapshotVersion == 2)
        #expect(state.orderedMessageIDs == [1])
        #expect(state.messagesByID[90] == nil)
        #expect(state.pendingEntries.map(\.actionID) == [waiting])
        #expect(state.view.messages == newPage.messages)
        #expect(state.streamState == nil)
        #expect(state.view.streamState == nil)
    }

    @Test func replacingHistoryRejectsOldPagesWhenTheResetVersionIsReused() {
        let chatID = fixtureChatID
        var state = ChatStoreState()
        state.seed(makePage(chatID: chatID, version: 2, ids: [2]))
        state.advanceSnapshotVersion(10)
        let oldPosition = state.historyPosition

        state.replaceHistory(with: makePage(chatID: chatID, version: 2, ids: [1]))

        let oldPage = makePage(chatID: chatID, version: 2, ids: [0])
        let oldApplied = state.applyOlderPage(oldPage, requestedAt: oldPosition)
        #expect(!oldApplied)
        #expect(state.orderedMessageIDs == [1])

        let newPosition = state.historyPosition
        let newPage = makePage(chatID: chatID, version: 2, ids: [3])
        let newApplied = state.applyOlderPage(newPage, requestedAt: newPosition)
        #expect(newApplied)
        #expect(state.orderedMessageIDs == [1, 3])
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
