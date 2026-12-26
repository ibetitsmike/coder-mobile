import CoderModels
import CoderTestSupport
import Foundation
import Observation
import Testing
@testable import ConversationFeature

/// Hand-written frames for events the captured turns do not hold, shaped
/// from `reference/types` (`ChatStreamEvent`, `ChatStreamRetry`, `ChatError`).
@MainActor
@Suite("Stream events")
struct StreamEventTests {
    private let chat = fixtureChatID

    private func textPart(_ text: String) -> String {
        #"{"type":"message_part","chat_id":"\#(chat)","message_part":{"role":"assistant","part":{"type":"text","text":"\#(text)"}}}"#
    }

    private func status(_ value: String) -> String {
        #"{"type":"status","chat_id":"\#(chat)","status":{"status":"\#(value)"}}"#
    }

    private func started() throws -> Replay {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        replay.feed(json: "[\(status("running")),\(textPart("Working on it"))]")
        #expect(replay.store.state.streamState?.responseText == "Working on it")
        return replay
    }

    @Test("An error event ends the turn, clears the stream and shows the reason")
    func errorEvent() throws {
        let replay = try started()
        replay.feed(json: #"[{"type":"error","chat_id":"\#(chat)","error":{"message":"Provider rejected the request","kind":"overloaded","provider":"anthropic","retryable":true,"status_code":529}}]"#)
        #expect(replay.store.state.streamState == nil)
        #expect(replay.store.state.chatStatus == .error)
        let shown = try #require(replay.store.state.shownError)
        #expect(shown.message == "Provider rejected the request")
        #expect(shown.provider == "anthropic")
        #expect(replay.store.cachedErrorReason == shown)
        #expect(replay.effects.statuses.last == .error)
    }

    @Test("A running status after an error clears the turn error")
    func errorClearedByNextTurn() throws {
        let replay = try started()
        replay.feed(json: #"[{"type":"error","chat_id":"\#(chat)","error":{"message":"boom","retryable":false}}]"#)
        replay.feed(json: "[\(status("running"))]")
        #expect(replay.store.state.shownError == nil)
        #expect(replay.store.cachedErrorReason == nil)
    }

    @Test("A retry event drops the partial stream and records the attempt")
    func retryEvent() throws {
        let replay = try started()
        replay.feed(json: #"[{"type":"retry","chat_id":"\#(chat)","retry":{"attempt":2,"delay_ms":4000,"error":"  Rate limited  ","kind":"rate_limit","provider":"openai","retrying_at":"2026-02-01T20:33:00.001233Z"}}]"#)
        #expect(replay.store.state.streamState == nil)
        let retry = try #require(replay.store.state.retryState)
        #expect(retry.attempt == 2)
        #expect(retry.kind == .rateLimit)
        #expect(retry.provider == "openai")

        // The next part means generation resumed.
        replay.feed(json: "[\(textPart("Back"))]")
        #expect(replay.store.state.retryState == nil)
        #expect(replay.store.state.streamState?.responseText == "Back")
    }

    @Test("A message of only parts leaves the store alone until the flush")
    func partOnlyMessageWaitsForFlush() throws {
        let replay = try started()
        let revision = replay.store.revision
        replay.controller.handleFrame(Data("[\(textPart(" one")),\(textPart(" two"))]".utf8))
        #expect(replay.store.revision == revision)
        #expect(replay.store.state.streamState?.responseText == "Working on it")
        replay.controller.flushNow()
        #expect(replay.store.revision == revision + 1)
        #expect(replay.store.state.streamState?.responseText == "Working on it one two")
        replay.controller.flushNow()
        #expect(replay.store.revision == revision + 1)
    }

    @Test("Parts wait for the scheduled flush, and messages before it share one flush")
    func scheduledFlush() throws {
        let flushes = PendingFlushes()
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"), scheduleFlush: flushes.add)
        replay.controller.handleFrame(Data("[\(status("running")),\(textPart("Working"))]".utf8))
        replay.controller.handleFrame(Data("[\(textPart(" on it"))]".utf8))
        #expect(flushes.pending.count == 1)
        #expect(replay.store.state.streamState?.responseText.isEmpty ?? true)

        flushes.runAll()
        #expect(replay.store.state.streamState?.responseText == "Working on it")

        // A retry drops the buffer, so the flush scheduled before it does
        // nothing.
        replay.controller.handleFrame(Data("[\(textPart(" more"))]".utf8))
        replay.controller.handleFrame(Data(#"[{"type":"retry","chat_id":"\#(chat)","retry":{"attempt":2,"delay_ms":4000,"error":"Rate limited","kind":"rate_limit","provider":"openai","retrying_at":"2026-02-01T20:33:00.001233Z"}}]"#.utf8))
        let revision = replay.store.revision
        flushes.runAll()
        #expect(replay.store.revision == revision)
        #expect(replay.store.state.streamState == nil)
    }

    @Test("A parts flush leaves the store's status, queue and messages unchanged for their readers")
    func flushKeepsNarrowFields() throws {
        let replay = try started()
        let store = replay.store
        #expect(store.chatStatus == .running)
        #expect(store.isStreaming)
        #expect(store.messages == store.view.messages)

        let changed = ObservedChange()
        withObservationTracking {
            _ = store.chatStatus
            _ = store.isStreaming
            _ = store.queuedMessages
            _ = store.messages
        } onChange: {
            changed.fired = true
        }
        replay.feed(json: "[\(textPart(" more"))]")
        #expect(store.state.streamState?.responseText == "Working on it more")
        #expect(!changed.fired)

        replay.feed(json: "[\(status("waiting"))]")
        #expect(changed.fired)
        #expect(store.chatStatus == .waiting)
    }

    @Test("A history reset drops messages from its ID once per version")
    func historyReset() throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        replay.feed(try Fixture.frames("turn-tools"))
        #expect(replay.messageIDs.count == 10)

        let reset = #"[{"type":"history_reset","chat_id":"\#(chat)","history_reset":{"from_message_id":792291},"snapshot_version":30}]"#
        let position = replay.store.state.historyPosition
        replay.feed(json: reset)
        #expect(replay.messageIDs == [792284, 792290])
        #expect(replay.effects.resets == 1)
        #expect(replay.store.state.syncedSnapshotVersion == 30)

        // An older page requested before the reset could hold deleted rows.
        let older = ChatMessagesResponse(messages: [], queuedMessages: [], hasMore: false)
        #expect(!replay.store.batchResult { $0.applyOlderPage(older, requestedAt: position) })
    }

    @Test("Parts after a completed turn are late leftovers and are dropped")
    func lateParts() throws {
        let replay = try started()
        replay.feed(json: "[\(status("waiting")),\(textPart(" more"))]")
        #expect(replay.store.state.streamState?.responseText == "Working on it")
        replay.feed(json: "[\(status("running")),\(textPart(" again"))]")
        #expect(replay.store.state.streamState?.responseText == "Working on it again")
    }

    @Test("A status for another chat becomes a subagent override")
    func subagentStatus() throws {
        let replay = try started()
        replay.feed(json: #"[{"type":"status","chat_id":"child-1","status":{"status":"running"}}]"#)
        #expect(replay.store.state.subagentStatusOverrides == ["child-1": .running])
        #expect(replay.store.state.chatStatus == .running)
    }

    @Test("A frame that does not decode reports an error and asks to reconnect")
    func undecodableFrame() throws {
        let replay = try started()
        var reconnects = 0
        replay.controller.requestReconnect = { reconnects += 1 }
        replay.feed(json: "{not json")
        #expect(reconnects == 1)
        #expect(replay.store.state.clientError != nil)
    }

    @Test("Opening a socket drops transport state before the replay")
    func openResetsTransport() throws {
        let replay = try started()
        replay.controller.handleOpen()
        #expect(replay.store.state.streamState == nil)
        #expect(replay.store.state.retryState == nil)
        #expect(replay.messageIDs == [792284, 792290])
    }
}

extension ChatStore {
    func batchResult<T>(_ body: (inout ChatStoreState) -> T) -> T {
        var result: T?
        batch { result = body(&$0) }
        return result!
    }
}

@MainActor
private final class PendingFlushes {
    var pending: [@MainActor () -> Void] = []

    func add(_ flush: @escaping @MainActor () -> Void) { pending.append(flush) }

    func runAll() {
        let due = pending
        pending.removeAll()
        for flush in due { flush() }
    }
}

private final class ObservedChange: @unchecked Sendable {
    var fired = false
}
