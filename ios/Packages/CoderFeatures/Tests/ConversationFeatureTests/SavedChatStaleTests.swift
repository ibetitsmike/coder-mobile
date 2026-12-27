import CoderAuth
import CoderRealtime
import CoderTestSupport
import Foundation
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
}
