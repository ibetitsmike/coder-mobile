import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

/// A pending send ends by its own result, driven through the calls
/// `ChatStreamController.handleEvents` makes for `message` and
/// `queue_update` events and those `runPendingAction` makes on tap, reply
/// and failure.
@Suite struct PendingSendTests {
    let chatID = "chat-1"
    let now = Timestamp(date: Date(timeIntervalSince1970: 1_000))

    func text(_ value: String) -> [ChatMessagePart] { [.text(ChatTextPart(text: value))] }

    func firstText(_ parts: [ChatMessagePart]?) -> String? {
        guard case .text(let part)? = parts?.first else { return nil }
        return part.text
    }

    func userMessage(_ id: Int64, _ value: String, queuedFrom: Int64? = nil) -> ChatMessage {
        ChatMessage(id: id, chatID: chatID, createdAt: now, role: .user, content: text(value), queuedMessageID: queuedFrom)
    }

    func row(_ id: Int64, _ value: String) -> ChatQueuedMessage {
        ChatQueuedMessage(id: id, chatID: chatID, content: text(value), busyBehavior: .queue, createdAt: now)
    }

    func send(_ value: String) -> PendingAction {
        .send(chatID: chatID, content: text(value), modelConfigID: nil, busyBehavior: .queue)
    }

    func queued(_ id: Int64) -> CreateChatMessageResponse { CreateChatMessageResponse(queuedMessageID: id) }

    let replied = Date(timeIntervalSince1970: 2_000)
    var withinWindow: Date { replied.addingTimeInterval(unconfirmedSendDelay - 1) }
    var afterWindow: Date { replied.addingTimeInterval(unconfirmedSendDelay) }

    func seeded(running: Bool) -> ChatStoreState {
        var state = ChatStoreState()
        state.seed(ChatMessagesResponse(messages: [userMessage(10, "m0")], queuedMessages: [], hasMore: false, snapshotVersion: 1))
        if running { state.applyServerChatStatus(.running) }
        return state
    }

    struct Shown: Equatable {
        var messages: [String]
        var rows: [String]
        var pendingRows: Int
        var pendingMessages: Int
    }

    func shown(_ state: ChatStoreState) -> Shown {
        let view = state.view
        return Shown(
            messages: view.messages.compactMap { firstText($0.content) },
            rows: view.queuedMessages.compactMap { firstText($0.content) },
            pendingRows: view.queuedMessages.filter { isPendingRowID($0.id) }.count,
            pendingMessages: view.messages.filter { isPendingRowID($0.id) }.count
        )
    }

    var unconfirmed: ChatDetailError { ChatDetailError(message: L10n.string("conversation.send.unconfirmed")) }

    @Test("A row another device queued does not end this client's pending send")
    func foreignRowKeepsOwnSend() {
        var state = seeded(running: true)
        _ = state.beginPendingAction(send("c1"))
        state.setQueuedMessages([row(500, "x1")], snapshotVersion: 2)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["x1", "c1"], pendingRows: 1, pendingMessages: 0))
    }

    @Test("Once the reply names the row, another device's row with the same text does not end the send")
    func replyIDBeatsEqualContent() {
        var state = seeded(running: true)
        let action = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: action, reply: queued(501))
        state.setQueuedMessages([row(500, "c1")], snapshotVersion: 1)
        #expect(shown(state).pendingRows == 1)
        state.setQueuedMessages([row(500, "c1"), row(501, "c1")], snapshotVersion: 2)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c1", "c1"], pendingRows: 0, pendingMessages: 0))
        #expect(state.clientError == nil)
    }

    @Test("The late result of a failed send does not end the next pending send")
    func lostReplyKeepsNextSend() {
        var state = seeded(running: true)
        let first = state.beginPendingAction(send("c1"))
        state.removePending(actionID: first)
        _ = state.beginPendingAction(send("c2"))
        state.setQueuedMessages([row(500, "c1")], snapshotVersion: 2)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c1", "c2"], pendingRows: 1, pendingMessages: 0))
    }

    @Test("The result of a send a failed edit dropped does not end the next pending send")
    func failedEditDropKeepsNextSend() {
        var state = seeded(running: true)
        _ = state.beginPendingAction(send("c1"))
        let edit = state.beginPendingAction(.edit(editedMessageID: 10, content: text("m0 edited")))
        state.removePending(actionID: edit)
        _ = state.beginPendingAction(send("c2"))
        state.setQueuedMessages([row(500, "c1")], snapshotVersion: 2)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c1", "c2"], pendingRows: 1, pendingMessages: 0))
    }

    @Test("A row deleted before this client saw it ends its send with a notice, and no other send shows twice")
    func unseenDeletedRowEndsWithNotice() {
        var state = seeded(running: true)
        let first = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: first, reply: queued(500), now: replied)
        let second = state.beginPendingAction(send("c2"))
        state.acceptPendingSend(actionID: second, reply: queued(501), now: replied)
        // One coalesced read: row 500 was created and deleted elsewhere, row 501 is live.
        state.setQueuedMessages([row(501, "c2")], snapshotVersion: 3, now: withinWindow)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c2", "c1"], pendingRows: 1, pendingMessages: 0))
        #expect(state.clientError == nil)
        state.setQueuedMessages([row(501, "c2")], snapshotVersion: 4, now: afterWindow)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c2"], pendingRows: 0, pendingMessages: 0))
        #expect(state.clientError == unconfirmed)
        state.upsertDurableMessages([userMessage(12, "c2", queuedFrom: 501)])
        state.setQueuedMessages([], snapshotVersion: 5, now: afterWindow)
        #expect(shown(state) == Shown(messages: ["m0", "c2"], rows: [], pendingRows: 0, pendingMessages: 0))
    }

    @Test("A later queue update soon after the reply keeps the send pending without a notice, and its row then ends it")
    func earlyLaterReadKeepsSendPending() {
        var state = seeded(running: true)
        let action = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: action, reply: queued(500), now: replied)
        state.setQueuedMessages([row(499, "x1")], snapshotVersion: 2, now: withinWindow)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["x1", "c1"], pendingRows: 1, pendingMessages: 0))
        #expect(state.clientError == nil)
        state.setQueuedMessages([row(499, "x1"), row(500, "c1")], snapshotVersion: 3, now: afterWindow)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["x1", "c1"], pendingRows: 0, pendingMessages: 0))
        #expect(state.clientError == nil)
    }

    @Test("A queue read that still ends a send as unconfirmed shows a notice that clears once its row arrives")
    func staleReadNoticeClears() {
        var state = seeded(running: true)
        let action = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: action, reply: queued(500), now: replied)
        state.setQueuedMessages([], snapshotVersion: 2, now: afterWindow)
        #expect(state.clientError == unconfirmed)
        state.setQueuedMessages([row(500, "c1")], snapshotVersion: 3, now: afterWindow)
        #expect(state.clientError == nil)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c1"], pendingRows: 0, pendingMessages: 0))
    }

    @Test("A queue update at or below the version the reply arrived at, or with no version, keeps an accepted send")
    func earlierOrUnversionedReadKeepsSend() {
        var state = seeded(running: true)
        state.advanceSnapshotVersion(5)
        let action = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: action, reply: queued(500), now: replied)
        state.setQueuedMessages([], snapshotVersion: 5, now: afterWindow)
        state.setQueuedMessages([], now: afterWindow)
        #expect(shown(state).pendingRows == 1)
        #expect(state.clientError == nil)
    }

    @Test("A reply that names nothing keeps content matching, and a later queue read ends the send without a notice")
    func undecodableReplyEndsQuietly() {
        var state = seeded(running: true)
        let action = state.beginPendingAction(send("c1"))
        state.acceptPendingSend(actionID: action, reply: nil, now: replied)
        state.setQueuedMessages([row(500, "x1")], snapshotVersion: 1, now: afterWindow)
        #expect(shown(state).pendingRows == 1)
        state.setQueuedMessages([row(500, "x1")], snapshotVersion: 2, now: afterWindow)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["x1"], pendingRows: 0, pendingMessages: 0))
        #expect(state.clientError == nil)
    }

    @Test("The stream storing a send's row before its reply ends the send, so the row shows once")
    func ownRowBeforeReplyShowsOnce() {
        var state = seeded(running: true)
        let action = state.beginPendingAction(send("c1"))
        state.setQueuedMessages([row(500, "c1")], snapshotVersion: 2)
        #expect(shown(state) == Shown(messages: ["m0"], rows: ["c1"], pendingRows: 0, pendingMessages: 0))
        state.acceptPendingSend(actionID: action, reply: queued(500))
        #expect(shown(state).rows == ["c1"])
    }

    @Test("A reply naming a message the stream already stored with other content ends the send")
    func replyNamesStoredMessage() {
        var state = seeded(running: false)
        let action = state.beginPendingAction(send("c1"))
        state.upsertDurableMessages([userMessage(11, "c1, as stored")])
        #expect(shown(state).pendingMessages == 1)
        state.acceptPendingSend(actionID: action, reply: CreateChatMessageResponse(messageID: 11))
        #expect(shown(state) == Shown(messages: ["m0", "c1, as stored"], rows: [], pendingRows: 0, pendingMessages: 0))
    }

    @Test("A queue_update frame's version reaches the store, so a later one ends an accepted send whose row it lacks")
    @MainActor
    func queueUpdateFrameCarriesItsVersion() throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        let version = replay.store.state.syncedSnapshotVersion
        replay.store.batch {
            let action = $0.beginPendingAction(.send(chatID: fixtureChatID, content: text("c1"), modelConfigID: nil, busyBehavior: .queue))
            // handleEvents applies a frame at the current time.
            $0.acceptPendingSend(actionID: action, reply: queued(500), now: Date().addingTimeInterval(-unconfirmedSendDelay))
        }
        let frame = #"[{"type":"queue_update","chat_id":"\#(fixtureChatID)","queued_messages":[],"snapshot_version":\#(version + 1)}]"#
        replay.feed(json: frame)
        #expect(replay.store.state.pendingEntries.isEmpty)
        #expect(replay.store.state.clientError == unconfirmed)
    }
}
