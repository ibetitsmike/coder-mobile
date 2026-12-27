import CoderModels
import CoderRealtime
import Foundation

// Port of AP/components/ChatConversation/chatStore.ts and chatError.ts.
// The web store is a closure over mutable state with listeners; here it is a
// value type that the observable `ChatStore` holds, so every mutation is a
// plain, testable function and one batch rebuilds the view once.

/// `ChatDetailError` (`chatError.ts:3-10`).
public struct ChatDetailError: Hashable, Sendable {
    public var message: String
    public var detail: String?
    public var kind: ChatErrorKind
    public var provider: String?
    public var retryable: Bool?
    public var statusCode: Int?

    public init(
        message: String,
        detail: String? = nil,
        kind: ChatErrorKind = .generic,
        provider: String? = nil,
        retryable: Bool? = nil,
        statusCode: Int? = nil
    ) {
        self.message = message
        self.detail = detail
        self.kind = kind
        self.provider = provider
        self.retryable = retryable
        self.statusCode = statusCode
    }

    /// `normalizeChatErrorPayload` (`chatError.ts:54-74`).
    public init?(normalizing error: ChatError?) {
        guard let error else { return nil }
        let message = error.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return nil }
        let detail = error.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            message: message,
            detail: nonEmpty(detail),
            kind: error.kind ?? .generic,
            provider: nonEmpty(error.provider?.trimmingCharacters(in: .whitespacesAndNewlines)),
            retryable: error.retryable,
            statusCode: (error.statusCode ?? 0) > 0 ? error.statusCode : nil
        )
    }
}

/// `getPersistedDetailError` (`chatError.ts:76-92`).
func persistedDetailError(chatStatus: ChatStatus?, chat: Chat?, cachedError: ChatDetailError?) -> ChatDetailError? {
    guard chatStatus == .error else { return nil }
    return cachedError ?? ChatDetailError(normalizing: chat?.lastError)
}

/// `chatStore.ts:66-76`. `requires_action` counts: the server is blocked on a
/// client-executed tool call and accepts an interrupt to cancel it.
public func isActiveChatStatus(_ status: ChatStatus?) -> Bool {
    status == .running || status == .requiresAction || status == .interrupting
}

/// A turn completes in `waiting`, or in `paused` when the queue head is under
/// edit (`chatStore.ts:78-84`).
func isTurnCompletedChatStatus(_ status: ChatStatus) -> Bool {
    status == .waiting || status == .paused
}

/// A user request whose direct effect shows from the tap until the stream
/// stores its result (`chatStore.ts:86-112`).
public enum PendingAction: Hashable, Sendable {
    case edit(editedMessageID: Int64, content: [ChatMessagePart])
    case send(chatID: String, content: [ChatMessagePart], modelConfigID: String?, busyBehavior: ChatBusyBehavior)
    case deleteQueued(queuedMessageID: Int64)
    case promoteQueued(queuedMessageID: Int64)
    /// Editing begins or ends the row's edit; content is set for a save.
    case editQueued(queuedMessageID: Int64, editing: Bool, content: [ChatMessagePart]?)

    var queuedRowID: Int64? {
        switch self {
        case .deleteQueued(let id), .promoteQueued(let id), .editQueued(let id, _, _): id
        case .edit, .send: nil
        }
    }

    var isEditBegin: Bool {
        if case .editQueued(_, true, _) = self { return true }
        return false
    }

    var isSend: Bool {
        if case .send = self { return true }
        return false
    }

    var sentContent: [ChatMessagePart]? {
        if case .send(_, let content, _, _) = self { return content }
        return nil
    }
}

struct PendingEntry: Hashable, Sendable {
    var actionID: Int
    var action: PendingAction
    /// A send's or an edit's message, added to the end of the transcript.
    var message: ChatMessage?
    /// A send's new row, or the acted-on row as a promote or queued edit shows it.
    var row: ChatQueuedMessage?
    /// Set when the server accepted a send.
    var accepted: AcceptedSend?
}

struct AcceptedSend: Hashable, Sendable {
    /// The reply's IDs, nil when the reply could not be decoded.
    var reply: CreateChatMessageResponse?
    /// `syncedSnapshotVersion` when the reply arrived.
    var atVersion: Int
    var at: Date

    var namesResult: Bool { reply?.messageID != nil || reply?.queuedMessageID != nil }
}

/// A user message or queued row that the store had not received before.
private struct NewUserContent {
    var content: [ChatMessagePart]
    var messageID: Int64?
    var queuedMessageID: Int64?

    func isResult(of reply: CreateChatMessageResponse) -> Bool {
        (reply.messageID != nil && reply.messageID == messageID)
            || (reply.queuedMessageID != nil && reply.queuedMessageID == queuedMessageID)
    }
}

/// The derived messages, queue and stream state the UI renders, with pending
/// actions applied (`chatStore.ts:667-670`, `chatStore.ts:801-834`).
public struct ChatView: Hashable, Sendable {
    public var messagesByID: [Int64: ChatMessage] = [:]
    public var orderedMessageIDs: [Int64] = []
    public var queuedMessages: [ChatQueuedMessage] = []
    public var streamState: StreamState?

    /// The shown messages, oldest first. They include pending rows, so check
    /// an ID with `isPendingRowID` before sending it to the server.
    public var messages: [ChatMessage] {
        orderedMessageIDs.compactMap { messagesByID[$0] }
    }

    var latestMessage: ChatMessage? {
        orderedMessageIDs.last.flatMap { messagesByID[$0] }
    }
}

/// A pending message or queued row takes its ID from the top of the safe
/// integer range, above every ID the database assigns (`chatStore.ts:672-680`).
let maxSafeInteger: Int64 = 9_007_199_254_740_991
private let pendingRowIDFloor: Int64 = maxSafeInteger - (1 << 32)
/// How long after a send's reply a later `queue_update` without its result
/// ends the send as unconfirmed.
let unconfirmedSendDelay: TimeInterval = 5

/// Whether a shown message or queued row comes from a pending action. The
/// server does not know such an ID, so nothing may act on it by ID.
public func isPendingRowID(_ id: Int64) -> Bool { id > pendingRowIDFloor }

private func isSteerRow(_ row: ChatQueuedMessage) -> Bool { row.busyBehavior == .steer }

/// The queue holds the steer lane first, then the queue lane (`chatStore.ts:685-696`).
private func appendToLane(_ rows: [ChatQueuedMessage], _ row: ChatQueuedMessage) -> [ChatQueuedMessage] {
    guard isSteerRow(row) else { return rows + [row] }
    return rows.filter(isSteerRow) + [row] + rows.filter { !isSteerRow($0) }
}

/// The rows the server sends next: the steer lane, or the first row when the
/// steer lane is empty. A row under edit holds them (`chatStore.ts:698-707`).
private func nextDelivery(_ rows: [ChatQueuedMessage]) -> [ChatQueuedMessage] {
    let steerLane = rows.filter(isSteerRow)
    let next = steerLane.isEmpty ? Array(rows.prefix(1)) : steerLane
    return next.contains { $0.editingSince != nil } ? [] : next
}

/// Whether the stored queue holds the result of an action on a queued row
/// (`chatStore.ts:724-739`).
private func queueHoldsResult(_ action: PendingAction, _ rows: [ChatQueuedMessage]) -> Bool {
    guard let rowID = action.queuedRowID else { return false }
    guard let row = rows.first(where: { $0.id == rowID }) else { return true }
    switch action {
    case .promoteQueued: return isSteerRow(row)
    case .editQueued(_, let editing, _): return (row.editingSince != nil) == editing
    default: return false
    }
}

/// A position in the history that an older page was requested from.
public struct HistoryPosition: Equatable, Sendable {
    public var resetVersion: Int
    public var generation: Int

    public init(resetVersion: Int, generation: Int) {
        self.resetVersion = resetVersion
        self.generation = generation
    }
}

/// The per-chat store state (`chatStore.ts:124-147`, `chatStore.ts:217-230`).
public struct ChatStoreState: Sendable {
    public private(set) var messagesByID: [Int64: ChatMessage] = [:]
    /// Ascending by ID: `created_at` is shared across an insert batch, so
    /// only the ID gives append order.
    public private(set) var orderedMessageIDs: [Int64] = []
    public internal(set) var streamState: StreamState?
    public internal(set) var chatStatus: ChatStatus?
    /// A failure of this client, such as a rejected request.
    public internal(set) var clientError: ChatDetailError?
    /// The stream stopped reconnecting; only Retry reopens it.
    public internal(set) var streamFailure: ChatDetailError?
    public internal(set) var retryState: RetryState?
    /// The error the chat's last reported turn ended with.
    public internal(set) var turnError: ChatDetailError?
    public internal(set) var reconnectState: ReconnectSchedule?
    public private(set) var queuedMessages: [ChatQueuedMessage] = []
    public internal(set) var subagentStatusOverrides: [String: ChatStatus] = [:]
    public private(set) var hasMoreMessages = false
    /// The prompt that starts the turn of the oldest stored message, as the server's pages report it.
    public private(set) var turnStartID: Int64?
    /// Queued row IDs that stored messages were delivered from. Only grows.
    private(set) var deliveredQueuedIDs: Set<Int64> = []
    private(set) var pendingEntries: [PendingEntry] = []

    /// The highest snapshot version of the newest page and the applied events.
    public private(set) var syncedSnapshotVersion = 0
    /// Every reset at or below this version is in the store.
    private(set) var historyResetVersion = 0
    /// Grows when the whole history is replaced, because the restored server
    /// can reuse a version.
    private(set) var historyGeneration = 0
    private var nextPendingActionID = 1
    private var nextPendingRowID = maxSafeInteger
    /// The highest message ID and the queued row IDs the store has received.
    /// The server can deliver a steer row before an older queue row, so rows
    /// have no highest ID.
    private var highestMessageID: Int64 = 0
    private var receivedQueuedIDs: Set<Int64> = []
    /// The replies of sends ended as unconfirmed whose result has not
    /// arrived since.
    private var unconfirmedReplies: [CreateChatMessageResponse] = []

    public init() {}

    public var shownError: ChatDetailError? { streamFailure ?? clientError ?? turnError }

    public var historyPosition: HistoryPosition {
        HistoryPosition(resetVersion: historyResetVersion, generation: historyGeneration)
    }

    /// The oldest stored message's ID. Unlike the oldest shown row, it is
    /// never a pending row's ID, so it is a valid `before_id`.
    public var oldestStoredMessageID: Int64? { orderedMessageIDs.first }

    // MARK: Seeding and durable messages

    /// Fills a new store with the newest messages page (`chatStore.ts:346-358`).
    public mutating func seed(_ page: ChatMessagesResponse) {
        syncedSnapshotVersion = page.snapshotVersion ?? 0
        historyResetVersion = syncedSnapshotVersion
        recordReceivedIDs(page.messages, page.queuedMessages)
        messagesByID = Dictionary(page.messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        orderedMessageIDs = messagesByID.keys.sorted()
        queuedMessages = page.queuedMessages
        hasMoreMessages = page.hasMore
        turnStartID = page.turnStartID
        deliveredQueuedIDs = Set(page.messages.compactMap(\.queuedMessageID))
    }

    /// Replaces history after a server restore, whose message IDs and snapshot
    /// version can be lower. Only a send that still waits for its reply
    /// survives, because every other action names an ID of the old history.
    /// History-derived IDs and replies are rebuilt from `page`.
    public mutating func replaceHistory(with page: ChatMessagesResponse) {
        highestMessageID = 0
        receivedQueuedIDs = []
        unconfirmedReplies = []
        streamState = nil
        pendingEntries.removeAll { !$0.action.isSend || $0.accepted != nil }
        historyGeneration += 1
        seed(page)
    }

    /// `writeMessages` (`chatStore.ts:360-392`): an identical message is a
    /// no-op and a changed one replaces the held copy.
    private mutating func writeMessages(_ messages: [ChatMessage]) {
        var inserted = false
        var changed = false
        for message in messages where messagesByID[message.id] != message {
            if messagesByID.updateValue(message, forKey: message.id) == nil { inserted = true }
            changed = true
        }
        guard changed else { return }
        if inserted { orderedMessageIDs = messagesByID.keys.sorted() }
        deliveredQueuedIDs.formUnion(messages.compactMap(\.queuedMessageID))
    }

    public mutating func upsertDurableMessages(_ messages: [ChatMessage]) {
        guard !messages.isEmpty else { return }
        writeMessages(messages)
        endPending(messages, storedQueue: nil)
    }

    public mutating func applyMessageParts(_ parts: [ChatMessagePart]) {
        for part in parts {
            streamState = applyMessagePart(streamState, part)
        }
    }

    /// `snapshotVersion` is the `queue_update`'s, 0 when it carries none.
    public mutating func setQueuedMessages(_ rows: [ChatQueuedMessage], snapshotVersion: Int = 0, now: Date = Date()) {
        if queuedMessages != rows { queuedMessages = rows }
        endPending([], storedQueue: rows, queueVersion: snapshotVersion, now: now)
    }

    /// Applies a `history_reset`: drops the messages with IDs at or above
    /// `fromID`, once per version (`chatStore.ts:442-456`).
    public mutating func resetHistory(from fromID: Int64, snapshotVersion: Int) {
        guard snapshotVersion > historyResetVersion else { return }
        historyResetVersion = snapshotVersion
        messagesByID = messagesByID.filter { $0.key < fromID }
        orderedMessageIDs = orderedMessageIDs.filter { $0 < fromID }
    }

    /// Adds an older page fetched before `oldestStoredMessageID`. Returns
    /// false and drops the page when the history changed during the request,
    /// because it can hold messages the edit deleted or belong to the replaced
    /// history; held messages are never overwritten (`chatStore.ts:457-479`).
    @discardableResult
    public mutating func applyOlderPage(_ page: ChatMessagesResponse, requestedAt position: HistoryPosition) -> Bool {
        guard position == historyPosition else { return false }
        let older = page.messages.filter { messagesByID[$0.id] == nil }
        writeMessages(older)
        hasMoreMessages = page.hasMore
        if !older.isEmpty, let turnStartID = page.turnStartID {
            self.turnStartID = turnStartID
        }
        return true
    }

    // MARK: Status, errors and transport

    public mutating func applyServerChatStatus(_ status: ChatStatus) {
        chatStatus = status
        if status != .error { turnError = nil }
    }

    public mutating func advanceSnapshotVersion(_ version: Int) {
        syncedSnapshotVersion = max(syncedSnapshotVersion, version)
    }

    /// Drops transport-scoped state when a socket opens, before any replay
    /// arrives (`chatStore.ts:611-627`).
    public mutating func resetTransportReplayState() {
        reconnectState = nil
        streamState = nil
        clientError = nil
        streamFailure = nil
        retryState = nil
    }

    /// Resets what belongs to one visit. Messages and the queue stay
    /// (`chatStore.ts:641-663`).
    public mutating func resetTransientState() {
        streamState = nil
        chatStatus = nil
        clientError = nil
        streamFailure = nil
        retryState = nil
        turnError = nil
        reconnectState = nil
        subagentStatusOverrides = [:]
    }

    // MARK: Pending actions

    /// Adds a pending action and returns its ID, for `removePending` when
    /// the request fails (`chatStore.ts:500-541`).
    public mutating func beginPendingAction(_ action: PendingAction, now: Date = Date()) -> Int {
        let actionID = nextPendingActionID
        nextPendingActionID += 1
        // The server runs a turn for an earlier pending message by the time
        // this request arrives.
        let runsTurn = isActiveChatStatus(chatStatus) || pendingEntries.contains { $0.message != nil }
        var entry = PendingEntry(actionID: actionID, action: action)
        pendingEffect(&entry, view: view, runsTurn: runsTurn, now: now)
        let rowID = action.queuedRowID
        var isEdit = false
        if case .edit = action { isEdit = true }
        pendingEntries = pendingEntries.filter { earlier in
            // A queued row has one pending action, the latest.
            (rowID == nil || earlier.action.queuedRowID != rowID)
                // A chat has one row under edit.
                && !(action.isEditBegin && earlier.action.isEditBegin)
                // A message edit deletes the edited message and those after
                // it, and clears the queue.
                && !(isEdit && earlier.action.queuedRowID == nil)
        } + [entry]
        return actionID
    }

    public mutating func removePending(actionID: Int) {
        pendingEntries.removeAll { $0.actionID == actionID }
    }

    /// Records a send's reply. A send whose result the store already holds
    /// ends now.
    public mutating func acceptPendingSend(actionID: Int, reply: CreateChatMessageResponse?, now: Date = Date()) {
        guard let index = pendingEntries.firstIndex(where: { $0.actionID == actionID && $0.action.isSend }) else { return }
        pendingEntries[index].accepted = AcceptedSend(reply: reply, atVersion: syncedSnapshotVersion, at: now)
        if let reply, holdsResult(reply) { pendingEntries.remove(at: index) }
    }

    private mutating func takePendingRowID() -> Int64 {
        defer { nextPendingRowID -= 1 }
        return nextPendingRowID
    }

    /// What a pending action shows, computed at the tap from the shown state
    /// (`chatStore.ts:741-799`).
    private mutating func pendingEffect(_ entry: inout PendingEntry, view: ChatView, runsTurn: Bool, now: Date) {
        let nowStamp = Timestamp(date: now)
        switch entry.action {
        case .edit(let editedMessageID, let content):
            if var edited = view.messagesByID[editedMessageID] {
                edited.id = takePendingRowID()
                edited.content = content
                entry.message = edited
            }
        case .send(let chatID, let content, let modelConfigID, let busyBehavior):
            let row = ChatQueuedMessage(
                id: takePendingRowID(),
                chatID: chatID,
                modelConfigID: modelConfigID,
                content: content,
                busyBehavior: busyBehavior,
                createdAt: nowStamp
            )
            if runsTurn || !nextDelivery(appendToLane(view.queuedMessages, row)).contains(row) {
                entry.row = row
            } else {
                entry.message = ChatMessage(
                    id: row.id,
                    chatID: chatID,
                    modelConfigID: modelConfigID,
                    createdAt: nowStamp,
                    role: .user,
                    content: content
                )
            }
        case .deleteQueued:
            break
        case .promoteQueued(let id):
            if var target = view.queuedMessages.first(where: { $0.id == id }) {
                target.busyBehavior = .steer
                target.editingSince = nil
                entry.row = target
            }
        case .editQueued(let id, let editing, let content):
            if var target = view.queuedMessages.first(where: { $0.id == id }) {
                target.content = content ?? target.content
                target.editingSince = editing ? (target.editingSince ?? nowStamp) : nil
                entry.row = target
            }
        }
    }

    /// The user content in `messages` and `rows` the store had not received,
    /// by the rules of `countNewUserContent` (`chatStore.ts:284-298`).
    private func newUserContent(_ messages: [ChatMessage], _ rows: [ChatQueuedMessage]) -> [NewUserContent] {
        let newMessages = messages.filter { message in
            guard message.role == .user else { return false }
            if let queuedID = message.queuedMessageID { return !receivedQueuedIDs.contains(queuedID) }
            return message.id > highestMessageID
        }.map { NewUserContent(content: $0.content ?? [], messageID: $0.id, queuedMessageID: $0.queuedMessageID) }
        let newRows = rows.filter { !receivedQueuedIDs.contains($0.id) }
            .map { NewUserContent(content: $0.content, queuedMessageID: $0.id) }
        return newMessages + newRows
    }

    private mutating func recordReceivedIDs(_ messages: [ChatMessage], _ rows: [ChatQueuedMessage]) {
        for message in messages {
            highestMessageID = max(highestMessageID, message.id)
            if let queuedID = message.queuedMessageID { receivedQueuedIDs.insert(queuedID) }
        }
        for row in rows { receivedQueuedIDs.insert(row.id) }
    }

    /// Whether the store holds, or has received, the message or row a send's
    /// reply names.
    private func holdsResult(_ reply: CreateChatMessageResponse) -> Bool {
        if let id = reply.messageID, messagesByID[id] != nil { return true }
        if let id = reply.queuedMessageID, receivedQueuedIDs.contains(id) { return true }
        return false
    }

    /// An edit of M ends when M is gone and a later user message is stored.
    /// A send ends by its own result: the message or row its reply names,
    /// or, while no reply names one, new user content equal to what it sent.
    /// The web ends the oldest sends by a count of new user content
    /// (`chatStore.ts:315-344`), so another device's message ended this
    /// client's send. A stored queue also ends the queued-row actions whose
    /// result it holds.
    private mutating func endPending(
        _ messages: [ChatMessage],
        storedQueue: [ChatQueuedMessage]?,
        queueVersion: Int = 0,
        now: Date = Date()
    ) {
        var unclaimed = newUserContent(messages, storedQueue ?? [])
        recordReceivedIDs(messages, storedQueue ?? [])
        var ended = Set<Int>()
        for entry in pendingEntries {
            guard let reply = entry.accepted?.reply, entry.accepted?.namesResult == true else { continue }
            unclaimed.removeAll { $0.isResult(of: reply) }
            if holdsResult(reply) { ended.insert(entry.actionID) }
        }
        for entry in pendingEntries {
            guard case .edit(let editedID, _) = entry.action,
                  messagesByID[editedID] == nil,
                  let editMessage = messages.first(where: { $0.role == .user && $0.id > editedID })
            else { continue }
            ended.insert(entry.actionID)
            unclaimed.removeAll { $0.messageID == editMessage.id }
        }
        for item in unclaimed {
            let match = pendingEntries.first { entry in
                entry.accepted?.namesResult != true && !ended.contains(entry.actionID) && entry.action.sentContent == item.content
            }
            if let match { ended.insert(match.actionID) }
        }
        endUnconfirmedSends(queueVersion: queueVersion, now: now, ended: &ended)
        pendingEntries.removeAll { entry in
            ended.contains(entry.actionID) || (storedQueue.map { queueHoldsResult(entry.action, $0) } ?? false)
        }
        clearUnconfirmedErrorOnceDelivered()
    }

    /// A `queue_update` holds the queue and follows every message stored at
    /// or below its version, so an accepted send whose result is still
    /// missing from a later one is gone, or was never shown here. It ends
    /// with a notice instead of waiting forever. The reply carries no
    /// snapshot version, so a `queue_update` read before the send committed
    /// can arrive after its reply; in a busy chat that is common soon after
    /// the reply, so only one that arrives `unconfirmedSendDelay` later
    /// ends the send. Should a stale one still end it, the notice clears
    /// once the result arrives.
    private mutating func endUnconfirmedSends(queueVersion: Int, now: Date, ended: inout Set<Int>) {
        guard queueVersion > 0 else { return }
        for entry in pendingEntries where !ended.contains(entry.actionID) {
            guard let accepted = entry.accepted,
                  queueVersion > accepted.atVersion,
                  now.timeIntervalSince(accepted.at) >= unconfirmedSendDelay
            else { continue }
            ended.insert(entry.actionID)
            if accepted.namesResult, let reply = accepted.reply {
                unconfirmedReplies.append(reply)
                clientError = unconfirmedSendError
            }
        }
    }

    private var unconfirmedSendError: ChatDetailError {
        ChatDetailError(message: L10n.string("conversation.send.unconfirmed"))
    }

    private mutating func clearUnconfirmedErrorOnceDelivered() {
        guard !unconfirmedReplies.isEmpty else { return }
        unconfirmedReplies = unconfirmedReplies.filter { !holdsResult($0) }
        if unconfirmedReplies.isEmpty, clientError == unconfirmedSendError {
            clientError = nil
        }
    }

    // MARK: View

    /// `buildView` and `buildShownQueue` (`chatStore.ts:801-871`).
    public var view: ChatView {
        var shown = ChatView(
            messagesByID: messagesByID,
            orderedMessageIDs: orderedMessageIDs,
            queuedMessages: queuedMessages,
            streamState: streamState
        )
        for entry in pendingEntries {
            if case .edit(let fromID, _) = entry.action {
                // Hides the transcript from the edited message on, and the
                // response the agent is writing.
                shown.messagesByID = shown.messagesByID.filter { $0.key < fromID }
                shown.orderedMessageIDs = shown.orderedMessageIDs.filter { $0 < fromID }
                shown.streamState = nil
            }
            if let message = entry.message {
                shown.messagesByID[message.id] = message
                shown.orderedMessageIDs.append(message.id)
            }
        }

        var rows = queuedMessages
        for entry in pendingEntries {
            let rowID = entry.action.queuedRowID
            let others = rows.filter { $0.id != rowID }
            switch entry.action {
            case .deleteQueued:
                rows = others
            case .editQueued(_, let editing, _) where entry.row != nil:
                // A chat has at most one row under edit.
                rows = rows.map { other in
                    if other.id == rowID { return entry.row! }
                    if editing, other.editingSince != nil {
                        var cleared = other
                        cleared.editingSince = nil
                        return cleared
                    }
                    return other
                }
            default:
                if let row = entry.row, entry.action.isSend || others.count < rows.count {
                    // A send's row, or a promoted row the queue still holds.
                    rows = appendToLane(others, row)
                }
            }
        }
        // The stream can store a row's message before the queue_update that
        // removes the row.
        rows.removeAll { deliveredQueuedIDs.contains($0.id) }
        shown.queuedMessages = rows
        return shown
    }

    /// Awaiting the first stream chunk: no stream state, the latest shown
    /// message is neither an assistant message nor a pending row, and the
    /// chat is running (`chatStore.ts:908-921`).
    public func isAwaitingFirstStreamChunk(in view: ChatView) -> Bool {
        let latest = view.latestMessage
        if view.streamState != nil || latest?.role == .assistant || latest.map({ isPendingRowID($0.id) }) == true {
            return false
        }
        return chatStatus == .running
    }
}
