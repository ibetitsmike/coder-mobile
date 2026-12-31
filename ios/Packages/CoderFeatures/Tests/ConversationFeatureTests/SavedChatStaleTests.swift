import CoderAuth
import CoderRealtime
import CoderVoice
import CoderTestSupport
import Foundation
import QueryCache
@testable import CoderModels
import Testing
@testable import ConversationFeature

private func staleStatus(_ chatID: String, _ status: ChatStatus) -> RealtimeEvent {
    let event = ChatStreamEvent(type: .status, chatID: chatID, status: ChatStreamStatus(status: status))
    return .frame(.binary(try! WireJSON.encoder.encode([event])))
}

private func staleDisconnect() -> RealtimeEvent {
    .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: .now))
}

private func staleMessage(_ id: Int64, _ chatID: String, _ role: ChatMessageRole, _ text: String) -> ChatMessage {
    ChatMessage(
        id: id, chatID: chatID, createdAt: Timestamp(date: Date(timeIntervalSince1970: Double(id))),
        role: role, content: [.text(ChatTextPart(text: text))]
    )
}

private func staleFrame(_ events: [ChatStreamEvent]) -> RealtimeEvent {
    .frame(.binary(try! WireJSON.encoder.encode(events)))
}

private func runningToolStream(chatID: String) -> [RealtimeEvent] {
    let events = [
        ChatStreamEvent(type: .status, chatID: chatID, status: ChatStreamStatus(status: .running)),
        ChatStreamEvent(
            type: .messagePart, chatID: chatID,
            messagePart: ChatStreamMessagePart(
                role: .assistant,
                part: .toolCall(ChatToolCallPart(toolCallID: "partial", toolName: "execute"))
            )
        ),
        ChatStreamEvent(
            type: .messagePart, chatID: chatID,
            messagePart: ChatStreamMessagePart(
                role: .assistant,
                part: .toolResult(ChatToolResultPart(
                    toolCallID: "partial", toolName: "execute", resultDelta: "partial output"
                ))
            )
        ),
        ChatStreamEvent(
            type: .messagePart, chatID: chatID,
            messagePart: ChatStreamMessagePart(
                role: .assistant,
                part: .toolCall(ChatToolCallPart(toolCallID: "unfinished", toolName: "execute"))
            )
        ),
    ]
    return [.frame(.binary(try! WireJSON.encoder.encode(events)))]
}

@MainActor
@Suite struct SavedChatStaleTests {
    private let open = SavedChatOpenTests()

    private func runningChat() throws -> Chat {
        var chat = try open.chat()
        chat.status = .running
        return chat
    }

    private func makeModel(
        chat: Chat, page: ChatMessagesResponse, copies: SavedCopies?,
        events: @escaping @Sendable (Int) async -> [RealtimeEvent]
    ) -> ConversationModel {
        let script = SavedChatScript()
        return open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat }, fetchMessages: { _, _, _, _ in page }, events: events
        )
    }

    @Test func runningCopyIsStaleUntilTheServerConfirmsIt() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try runningChat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        try await open.writeCopy(copies, chat: chat, page: page)
        let model = makeModel(chat: chat, page: page, copies: copies) { _ in [staleDisconnect()] }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.pageState == .loaded && model.store?.savedAt != nil }
        let transcript = try #require(model.transcript)
        #expect(model.isStale && model.wasWorking)
        #expect(transcript.chatStatus == .waiting)
        #expect(transcript.liveStatus.phase == .idle)
    }

    @Test func confirmedCopyShowsItsRealRunningStatus() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try runningChat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        try await open.writeCopy(copies, chat: chat, page: page)
        let model = makeModel(chat: chat, page: page, copies: copies) { _ in
            [.open, staleStatus(chat.id, .running)]
        }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.store != nil && model.store?.savedAt == nil && model.transcript?.chatStatus == .running
        }
        #expect(!model.isStale && !model.wasWorking)
        #expect(model.transcript?.chatStatus == .running)
    }

    @Test func unreachableConfirmedChatRecoversWhenReachable() async throws {
        let chat = try runningChat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        let model = makeModel(chat: chat, page: page, copies: nil) { _ in
            [.open, staleStatus(chat.id, .running)]
        }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.store != nil && model.transcript?.chatStatus == .running }
        model.isServerUnreachable = { true }
        let stale = try #require(model.transcript)
        #expect(model.isStale && model.wasWorking)
        #expect(stale.chatStatus == .waiting)
        #expect(stale.liveStatus.phase == .idle)
        model.isServerUnreachable = { false }
        #expect(!model.isStale && !model.wasWorking)
        #expect(model.transcript?.chatStatus == .running)
    }

    @Test func headerShowsAnOpenQuestionLikeTheRow() async throws {
        var chat = try open.chat()
        chat.status = .waiting
        chat.archived = false
        chat.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
        let id = chat.id
        let page = open.makePage(chatID: id, messageIDs: [10, 11], version: 7)
        let cache = QueryCache()
        let model = open.makeModel(
            chat: chat, copies: nil, script: SavedChatScript(),
            getChat: { [chat] _ in chat }, fetchMessages: { _, _, _, _ in page },
            events: { _ in [.open, staleStatus(id, .waiting)] }, cache: cache
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.transcript?.chatStatus == .waiting && model.chat != nil }
        #expect(model.headerStatus == .requiresAction)
        cache.mergeForkActivity([.init(chatID: id, activity: .init(waitsForAnswer: false))])
        #expect(model.headerStatus == nil)
    }

    @Test func aRunningToolStopsWhenTheConnectionIsLost() async throws {
        let chat = try runningChat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        let model = makeModel(chat: chat, page: page, copies: nil) { _ in
            [.open] + runningToolStream(chatID: chat.id)
        }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.transcript?.streamTools.map(\.status) == [.running, .running]
        }
        let online = try #require(model.transcript)
        #expect(online.streamTools.map(\.status) == [.running, .running])

        model.isServerUnreachable = { true }
        let stale = try #require(model.transcript)
        #expect(stale.streamTools.map(\.status) == [.completed, .completed])
        let partial = try #require(stale.streamTools.first { $0.id == "partial" })
        #expect(partial.result == .string("partial output"))

        model.isServerUnreachable = { false }
        #expect(model.transcript?.streamTools.map(\.status) == [.running, .running])
    }

    @Test func savedErrorSurvivesStaleTranscriptDerivation() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        var chat = try open.chat()
        chat.status = .error
        chat.lastError = ChatError(message: "Saved failure", retryable: false)
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        try await open.writeCopy(copies, chat: chat, page: page)
        let model = makeModel(chat: chat, page: page, copies: copies) { _ in [staleDisconnect()] }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.pageState == .loaded && model.store?.savedAt != nil }
        let transcript = try #require(model.transcript)
        #expect(transcript.chatStatus == .error)
        guard case .failed(let error) = transcript.liveStatus.phase else {
            Issue.record("Expected the saved error")
            return
        }
        #expect(error.message == "Saved failure")
    }

    @Test func aMissingCopyIsKnownOnlyAfterTheLook() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        let script = SavedChatScript()
        let gate = SavedChatGate()
        defer { gate.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in
                await gate.wait()
                return page
            },
            events: { _ in [] }
        )
        model.isServerUnreachable = { true }
        #expect(!model.hasLookedForCopy)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.hasLookedForCopy }
        #expect(model.pageState == .loading)
    }

    @Test(arguments: [true, false])
    func savedCopyWaitsForTheFirstStreamStatus(_ secret: Bool) async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = ChatMessagesResponse(
            messages: [
                staleMessage(1, chat.id, .user, "Ask"),
                staleMessage(2, chat.id, .assistant, "Done."),
            ],
            queuedMessages: [], hasMore: false, turnStartID: 1, snapshotVersion: 7
        )
        try await open.writeCopy(copies, chat: chat, page: page)
        let newerMessages: [ChatMessage]
        if secret {
            newerMessages = VoiceModeModelTests().directQuestionMessages(chatID: chat.id, secret: true).map {
                var message = $0
                message.id += 10
                message.createdAt = Timestamp(date: Date(timeIntervalSince1970: Double(message.id)))
                return message
            }
        } else {
            newerMessages = [
                staleMessage(11, chat.id, .user, "Next"),
                staleMessage(12, chat.id, .assistant, "Done."),
            ]
        }
        let gate = SavedChatGate()
        defer { gate.release() }
        let fixture = try ComposerFixture(
            chat: ["status": "waiting"],
            copies: copies,
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    let task = Task {
                        await gate.wait()
                        continuation.yield(.open)
                        continuation.yield(staleFrame(newerMessages.map {
                            ChatStreamEvent(type: .message, chatID: chat.id, message: $0, snapshotVersion: 8)
                        }))
                        continuation.yield(staleStatus(chat.id, .waiting))
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue(["Postgres"]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .tapToSend),
            context: ToolPresentationContext(),
            audio: audio.audio
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        for _ in 0..<700 where model.machine.transcript.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.machine.transcript == "Postgres")
        model.sendNow()
        #expect(fixture.server.calls.isEmpty)
        #expect(model.machine.sendFailed)
        #expect(model.isChatLoading)
        gate.release()
        try await fixture.until { !model.isChatLoading }
        #expect(fixture.conversation.hasCaughtUp)
        if secret {
            let transcript = try #require(fixture.conversation.transcript)
            let reading = voiceTurnReading(transcript.parsedMessages)
            #expect(reading.asksForSecret)
            model.retry()
            try await fixture.until { speech.spoken.contains(reading.secretLines) }
            #expect(fixture.server.calls.isEmpty)
            #expect(!model.machine.canRetry)
        } else {
            model.retry()
            try await fixture.until { fixture.server.calls.count == 1 }
            #expect(fixture.server.calls == [.send(textBody("Postgres"))])
        }
    }

    @Test func aLoadedPageWithoutAStreamStatusIsCaughtUp() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.conversation.hasCaughtUp)
        #expect(!fixture.conversation.isReadingLastTurn)
    }

    @Test func aDisconnectMakesTheShownTurnUnreadUntilTheNextStatus() async throws {
        let firstStatus = SavedChatGate()
        let disconnect = SavedChatGate()
        let reconnect = SavedChatGate()
        defer {
            firstStatus.release()
            disconnect.release()
            reconnect.release()
        }
        let chat = try open.chat()
        let fixture = try ComposerFixture(
            chat: ["status": "waiting"],
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    let task = Task {
                        await firstStatus.wait()
                        continuation.yield(staleStatus(chat.id, .running))
                        await disconnect.wait()
                        continuation.yield(staleDisconnect())
                        await reconnect.wait()
                        continuation.yield(.open)
                        continuation.yield(staleStatus(chat.id, .waiting))
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        try await fixture.start()
        defer { fixture.stop() }
        firstStatus.release()
        try await fixture.until { fixture.conversation.transcript?.chatStatus == .running }
        #expect(!fixture.conversation.isReadingLastTurn)
        disconnect.release()
        try await fixture.until { fixture.conversation.isReadingLastTurn }
        #expect(!fixture.conversation.hasCaughtUp)
        reconnect.release()
        try await fixture.until {
            fixture.conversation.hasCaughtUp && !fixture.conversation.isReadingLastTurn
                && fixture.conversation.transcript?.chatStatus == .waiting
        }
    }
}
