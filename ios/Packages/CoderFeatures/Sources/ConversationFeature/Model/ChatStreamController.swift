import CoderModels
import CoderRealtime
import Foundation

// Port of the stream effect in AP/components/ChatConversation/useChatStore.ts
// (lines 128-475): event handling, part buffering and transport callbacks.

/// `normalizeRetryState` (`useChatStore.ts:35-41`).
func normalizeRetryState(_ retry: ChatStreamRetry) -> RetryState {
    let error = retry.error.trimmingCharacters(in: .whitespacesAndNewlines)
    return RetryState(
        attempt: max(1, retry.attempt),
        error: error.isEmpty ? L10n.string("conversation.retry.defaultBody") : error,
        kind: retry.kind ?? .generic,
        provider: nonEmpty(retry.provider?.trimmingCharacters(in: .whitespacesAndNewlines)),
        retryingAt: retry.retryingAt
    )
}

/// Reconnecting surfaces only when the drop interrupted active work and no
/// error is shown (`useChatStore.ts:43-47`).
func shouldSurfaceReconnectState(_ state: ChatStoreState, view: ChatView) -> Bool {
    state.shownError == nil
        && (view.streamState != nil || state.retryState != nil || isActiveChatStatus(state.chatStatus))
}

/// Side effects of stream events outside the store: the sidebar status patch
/// and cache invalidations.
@MainActor
public protocol ChatStreamEffects: AnyObject {
    func patchListStatus(chatID: String, status: ChatStatus)
    func durableMessagesArrived(chatID: String, messages: [ChatMessage])
    func historyWasReset(chatID: String)
    /// Messages with new IDs that arrived after the connection's catch-up.
    func liveMessagesArrived(_ messages: [ChatMessage])
}

/// Applies chat stream frames to a `ChatStore` exactly as the web does.
@MainActor
public final class ChatStreamController {
    public let store: ChatStore
    public weak var effects: (any ChatStreamEffects)?
    /// Closes the current socket so the loop reconnects with the last
    /// applied snapshot version.
    public var requestReconnect: () -> Void = {}
    /// Closes the socket for good: the same update failed to decode
    /// `maxDecodeFailures` times in a row.
    public var requestStop: () -> Void = {}
    static let maxDecodeFailures = 3

    private var partsBuffer: [ChatMessagePart] = []
    private var flushGeneration = 0
    private var flushScheduled = false
    /// Set when the stream reports a completed turn, cleared by any other
    /// status. While set, parts are late leftovers and are dropped.
    private var streamReportedTurnCompleted = false
    /// The server sends a connection's catch-up before its first status
    /// (`catchUpDone`, `chatStore.ts`).
    private var catchUpDone = false
    private var disposed = false
    /// Set by a frame that does not decode until the next socket opens:
    /// frames the socket delivered after it would move the resume version
    /// past the failed frame's events.
    private var awaitingReopen = false
    private var decodeFailures: (version: Int, count: Int)?
    private let scheduleFlush: @MainActor (@escaping @MainActor () -> Void) -> Void

    /// `scheduleFlush` decides when buffered parts apply. The default waits
    /// one main-actor turn, like the web's zero-delay timer.
    public init(
        store: ChatStore,
        effects: (any ChatStreamEffects)? = nil,
        scheduleFlush: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void = ChatStreamController.flushOnNextTurn
    ) {
        self.store = store
        self.effects = effects
        self.scheduleFlush = scheduleFlush
        store.batch { $0.resetTransientState() }
    }

    /// Ends the visit: drops buffered parts and resets transient state.
    public func dispose() {
        disposed = true
        discardBufferedParts()
        store.batch { $0.resetTransientState() }
    }

    // MARK: Transport callbacks

    /// Before the socket replays anything, drop transport-scoped state from
    /// the previous attempt (`useChatStore.ts:442-455`).
    public func handleOpen() {
        guard !disposed else { return }
        awaitingReopen = false
        catchUpDone = false
        store.batch { $0.resetTransportReplayState() }
        discardBufferedParts()
    }

    /// `useChatStore.ts:456-464`.
    public func handleDisconnect(_ schedule: ReconnectSchedule) {
        guard !disposed else { return }
        if shouldSurfaceReconnectState(store.state, view: store.view) {
            store.batch { $0.reconnectState = schedule }
        }
    }

    // MARK: Frames

    public func handleFrame(_ data: Data) {
        guard !disposed, !awaitingReopen else { return }
        #if DEBUG
        let decodeSpan = StreamPerfSpans.begin()
        let decoded = try? WireJSON.decoder.decode([ChatStreamEvent].self, from: data)
        StreamPerfSpans.end("stream.decode", decodeSpan)
        #else
        let decoded = try? WireJSON.decoder.decode([ChatStreamEvent].self, from: data)
        #endif
        guard let events = decoded else {
            // The message can hold events that a later event's version would
            // skip on reconnect, so reopen with the last applied version.
            discardBufferedParts()
            awaitingReopen = true
            let version = store.state.syncedSnapshotVersion
            let count = decodeFailures?.version == version ? (decodeFailures?.count ?? 0) + 1 : 1
            decodeFailures = (version, count)
            // Each replay from this version resends the same update.
            if count >= Self.maxDecodeFailures {
                store.batch {
                    $0.streamFailure = ChatDetailError(message: L10n.string("conversation.stream.stopped"))
                }
                requestStop()
                return
            }
            store.batch {
                $0.clientError = ChatDetailError(message: L10n.string("conversation.stream.parseError"))
            }
            requestReconnect()
            return
        }
        handleEvents(events)
    }

    /// One WebSocket message, applied as one batch (`useChatStore.ts:241-431`).
    public func handleEvents(_ events: [ChatStreamEvent]) {
        guard !disposed, !events.isEmpty else { return }
        let chatID = store.chatID
        // Most messages only carry parts, which change nothing but the
        // buffer until the flush. Skipping the batch spares a rerender per
        // message.
        if events.allSatisfy({ $0.type == .messagePart }) {
            var bufferedPart = false
            for event in events where bufferPart(event, chatID: chatID) {
                bufferedPart = true
            }
            if bufferedPart, store.state.retryState != nil {
                store.batch { $0.retryState = nil }
            }
            schedulePartsFlush()
            return
        }
        var pendingMessages: [ChatMessage] = []
        var needsStreamReset = false
        var listStatusPatches: [ChatStatus] = []
        var deliveredMessages: [ChatMessage] = []
        var liveMessages: [ChatMessage] = []
        var historyReset = false

        store.batch { state in
            @MainActor func flushMessages() {
                guard !pendingMessages.isEmpty else { return }
                if catchUpDone { liveMessages += pendingMessages.filter { state.messagesByID[$0.id] == nil } }
                state.upsertDurableMessages(pendingMessages)
                deliveredMessages += pendingMessages
                pendingMessages.removeAll()
            }

            for event in events {
                if event.type == .messagePart {
                    if bufferPart(event, chatID: chatID) { state.retryState = nil }
                    continue
                }

                if let eventChat = nonEmpty(event.chatID), eventChat != chatID {
                    if event.type == .status, let status = event.status?.status {
                        state.subagentStatusOverrides[eventChat] = status
                    }
                    continue
                }

                // The stream sets it on message, queue_update and history_reset.
                let version = Int(event.snapshotVersion ?? 0)
                state.advanceSnapshotVersion(version)

                // Every other event applies after the messages before it.
                if event.type != .message { flushMessages() }

                switch event.type {
                case .historyReset:
                    guard let fromID = event.historyReset?.fromMessageID else { continue }
                    discardBufferedParts()
                    state.streamState = nil
                    state.resetHistory(from: fromID, snapshotVersion: version)
                    historyReset = true
                    needsStreamReset = false
                case .previewReset:
                    discardBufferedParts()
                    state.streamState = nil
                case .message:
                    // Buffered parts apply before a durable message commits
                    // them. Other events must not flush, because some clear
                    // the stream and a flush would restore it.
                    flushBufferedParts(into: &state)
                    guard let message = event.message else { continue }
                    state.retryState = nil
                    pendingMessages.append(message)
                    if message.role == .assistant { needsStreamReset = true }
                case .queueUpdate:
                    state.setQueuedMessages(event.queuedMessages ?? [], snapshotVersion: version)
                case .status:
                    guard let status = event.status?.status else { continue }
                    streamReportedTurnCompleted = isTurnCompletedChatStatus(status)
                    state.retryState = nil
                    let previous = state.chatStatus
                    state.applyServerChatStatus(status)
                    catchUpDone = true
                    if streamReportedTurnCompleted { discardBufferedParts() }
                    if status != .error {
                        store.cachedErrorReason = nil
                        // Only an errored chat starting a new turn supersedes
                        // the stored error; a status from a turn that was
                        // already running must not clear a request failure.
                        if previous == .error { state.clientError = nil }
                    }
                    listStatusPatches.append(status)
                case .error:
                    let reason = ChatDetailError(normalizing: event.error)
                        ?? ChatDetailError(message: L10n.string("conversation.stream.processingFailed"))
                    // An error ends the turn, so no tool keeps spinning. Parts
                    // stay ungated: the next turn can send a part before its
                    // running status.
                    discardBufferedParts()
                    state.applyServerChatStatus(.error)
                    catchUpDone = true
                    state.turnError = reason
                    state.streamState = nil
                    state.retryState = nil
                    store.cachedErrorReason = reason
                    listStatusPatches.append(.error)
                case .retry:
                    guard let retry = event.retry else { continue }
                    discardBufferedParts()
                    state.streamState = nil
                    state.retryState = normalizeRetryState(retry)
                default:
                    // action_required and unknown types are ignored (docs/07 2.9).
                    continue
                }
            }

            flushMessages()

            // Clear the stream atomically with the durable commit so no
            // render shows both. Parts that followed the durable message
            // belong to the next step and apply right away.
            if needsStreamReset {
                state.streamState = nil
                if !partsBuffer.isEmpty {
                    flushBufferedParts(into: &state)
                }
            }
        }

        schedulePartsFlush()
        for status in listStatusPatches {
            effects?.patchListStatus(chatID: chatID, status: status)
        }
        if !deliveredMessages.isEmpty {
            effects?.durableMessagesArrived(chatID: chatID, messages: deliveredMessages)
        }
        if historyReset {
            effects?.historyWasReset(chatID: chatID)
        }
        // A later reset in the same batch can have deleted some.
        liveMessages.removeAll { store.state.messagesByID[$0.id] == nil }
        if !liveMessages.isEmpty { effects?.liveMessagesArrived(liveMessages) }
    }

    // MARK: Part buffer

    /// Buffers the part of a `message_part` event for this chat's running
    /// turn. Returns whether it did.
    private func bufferPart(_ event: ChatStreamEvent, chatID: String) -> Bool {
        if let eventChat = nonEmpty(event.chatID), eventChat != chatID { return false }
        if streamReportedTurnCompleted { return false }
        guard let part = event.messagePart?.part else { return false }
        partsBuffer.append(part)
        return true
    }

    private func flushBufferedParts(into state: inout ChatStoreState) {
        guard !partsBuffer.isEmpty else { return }
        flushGeneration += 1
        flushScheduled = false
        let parts = partsBuffer
        partsBuffer.removeAll()
        if !streamReportedTurnCompleted {
            state.applyMessageParts(parts)
        }
    }

    private func discardBufferedParts() {
        partsBuffer.removeAll()
        flushGeneration += 1
        flushScheduled = false
    }

    /// The web flushes on a zero-delay timer, coalescing parts from several
    /// WebSocket messages into one render (`useChatStore.ts:174-189`).
    private func schedulePartsFlush() {
        guard !flushScheduled, !partsBuffer.isEmpty else { return }
        flushScheduled = true
        let generation = flushGeneration
        scheduleFlush { [weak self] in
            guard let self, !self.disposed, self.flushScheduled, self.flushGeneration == generation else { return }
            self.flushNow()
        }
    }

    public static func flushOnNextTurn(_ flush: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            await Task.yield()
            flush()
        }
    }

    /// Applies buffered parts immediately. Tests call it instead of waiting
    /// for the scheduled flush.
    public func flushNow() {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("stream.flush", span) }
        #endif
        guard !partsBuffer.isEmpty else { return }
        store.batch { flushBufferedParts(into: &$0) }
    }
}
