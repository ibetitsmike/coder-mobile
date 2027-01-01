import CoderModels
import Foundation
import Observation

/// The observable per-chat store. It holds `ChatStoreState` and rebuilds the
/// shown view once per batch, so a WebSocket message that carries many
/// events renders once (`chatStore.ts:239-271`).
@MainActor
@Observable
public final class ChatStore {
    public let chatID: String
    public private(set) var state: ChatStoreState
    public private(set) var view: ChatView
    /// The page-level error reason for this chat (`setChatErrorReason` in
    /// the web page). Not transient: it survives a visit ending.
    public var cachedErrorReason: ChatDetailError?
    /// Counts the batches, so a reader can tell the state is unchanged
    /// without comparing it.
    @ObservationIgnored public private(set) var revision = 0
    /// When the server last confirmed the saved copy this store was opened from. Nil once the stream or a new page has confirmed it.
    public internal(set) var savedAt: Date?
    /// The journal's entries for the questions and plans sent through `bash`, and the calls they were read for. They stay with the store, so a next visit saves them again.
    var nestedCalls: [ChatNestedCall] = []
    var readNestedInputCalls: Set<NestedInputCall> = []
    /// The copy was written by another build, which can have dropped fields this one knows. Its snapshot version must not be used.
    @ObservationIgnored var isFromAnotherBuild = false

    // Narrow copies of `state` and `view`. A parts flush changes only the
    // stream, so a reader of these alone, such as the composer, does not
    // update on every flush while text streams.
    public private(set) var chatStatus: ChatStatus?
    public private(set) var isStreaming = false
    public private(set) var queuedMessages: [ChatQueuedMessage] = []
    /// `view.messages`.
    public private(set) var messages: [ChatMessage] = []

    public init(chatID: String, state: ChatStoreState = ChatStoreState()) {
        self.chatID = chatID
        self.state = state
        self.view = state.view
        chatStatus = state.chatStatus
        isStreaming = view.streamState != nil
        queuedMessages = view.queuedMessages
        messages = view.messages
    }

    public func batch(_ body: (inout ChatStoreState) -> Void) {
        var next = state
        body(&next)
        let nextView = next.view
        if next.chatStatus != chatStatus { chatStatus = next.chatStatus }
        if (nextView.streamState != nil) != isStreaming { isStreaming = nextView.streamState != nil }
        if nextView.queuedMessages != queuedMessages { queuedMessages = nextView.queuedMessages }
        if nextView.orderedMessageIDs != view.orderedMessageIDs || nextView.messagesByID != view.messagesByID {
            messages = nextView.messages
        }
        state = next
        view = nextView
        revision += 1
    }
}
