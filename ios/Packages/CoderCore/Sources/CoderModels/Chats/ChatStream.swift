import Foundation

// Mirrors codersdk/chats.go chat stream types (reference/types/agents.ts lines
// 1901-1987, 2045-2049). See handoff docs/05 section 2 for the stream framing
// and event semantics.

/// `ChatStreamEventType`. An unknown value keeps the wire string so the stream
/// never drops an event kind this build does not know.
public enum ChatStreamEventType: WireEnum {
    case actionRequired
    case error
    case historyReset
    case message
    case messagePart
    case previewReset
    case queueUpdate
    case retry
    case status
    case unknown(String)

    public static let knownCases: [ChatStreamEventType] = [
        .actionRequired, .error, .historyReset, .message, .messagePart,
        .previewReset, .queueUpdate, .retry, .status,
    ]

    public var rawValue: String {
        switch self {
        case .actionRequired: "action_required"
        case .error: "error"
        case .historyReset: "history_reset"
        case .message: "message"
        case .messagePart: "message_part"
        case .previewReset: "preview_reset"
        case .queueUpdate: "queue_update"
        case .retry: "retry"
        case .status: "status"
        case .unknown(let value): value
        }
    }
}

/// `ChatStreamEvent`: one real-time update from a chat stream. Exactly one
/// payload field is set, the one its `type` names.
public struct ChatStreamEvent: Codable, Hashable, Sendable {
    public var type: ChatStreamEventType
    public var chatID: String
    public var message: ChatMessage?
    public var messagePart: ChatStreamMessagePart?
    public var status: ChatStreamStatus?
    public var error: ChatError?
    public var retry: ChatStreamRetry?
    /// Queued messages in delivery order: steer messages first, then queue
    /// messages.
    public var queuedMessages: [ChatQueuedMessage]?
    public var actionRequired: ChatStreamActionRequired?
    public var historyReset: ChatStreamHistoryReset?
    /// The chat's snapshot version when the change that the event reports was
    /// made. Set on the message, queue_update and history_reset events of
    /// streams opened with a snapshot_version.
    public var snapshotVersion: Int64?

    public init(
        type: ChatStreamEventType,
        chatID: String,
        message: ChatMessage? = nil,
        messagePart: ChatStreamMessagePart? = nil,
        status: ChatStreamStatus? = nil,
        error: ChatError? = nil,
        retry: ChatStreamRetry? = nil,
        queuedMessages: [ChatQueuedMessage]? = nil,
        actionRequired: ChatStreamActionRequired? = nil,
        historyReset: ChatStreamHistoryReset? = nil,
        snapshotVersion: Int64? = nil
    ) {
        self.type = type
        self.chatID = chatID
        self.message = message
        self.messagePart = messagePart
        self.status = status
        self.error = error
        self.retry = retry
        self.queuedMessages = queuedMessages
        self.actionRequired = actionRequired
        self.historyReset = historyReset
        self.snapshotVersion = snapshotVersion
    }

    enum CodingKeys: String, CodingKey {
        case type
        case chatID = "chat_id"
        case message
        case messagePart = "message_part"
        case status, error, retry
        case queuedMessages = "queued_messages"
        case actionRequired = "action_required"
        case historyReset = "history_reset"
        case snapshotVersion = "snapshot_version"
    }
}

/// `ChatStreamMessagePart`: a streamed message part update.
public struct ChatStreamMessagePart: Codable, Hashable, Sendable {
    public var role: ChatMessageRole?
    public var part: ChatMessagePart
    /// The history version of the episode this part belongs to.
    public var historyVersion: Int64?
    /// The generation attempt of the episode this part belongs to.
    public var generationAttempt: Int64?
    /// Within an episode, seq starts at 1 and increases by 1.
    public var seq: Int64?

    public init(
        role: ChatMessageRole? = nil,
        part: ChatMessagePart,
        historyVersion: Int64? = nil,
        generationAttempt: Int64? = nil,
        seq: Int64? = nil
    ) {
        self.role = role
        self.part = part
        self.historyVersion = historyVersion
        self.generationAttempt = generationAttempt
        self.seq = seq
    }

    enum CodingKeys: String, CodingKey {
        case role, part
        case historyVersion = "history_version"
        case generationAttempt = "generation_attempt"
        case seq
    }
}

/// `ChatStreamStatus`: an updated chat status.
public struct ChatStreamStatus: Codable, Hashable, Sendable {
    public var status: ChatStatus

    public init(status: ChatStatus) {
        self.status = status
    }
}

/// `ChatStreamHistoryReset`: the messages that an edit deleted. Delete every
/// message with `fromMessageID` or higher; the messages that follow were
/// written by the edit or after it and should be kept.
public struct ChatStreamHistoryReset: Codable, Hashable, Sendable {
    public var fromMessageID: Int64

    public init(fromMessageID: Int64) {
        self.fromMessageID = fromMessageID
    }

    enum CodingKeys: String, CodingKey {
        case fromMessageID = "from_message_id"
    }
}

/// `ChatStreamRetry`: an auto-retry status event, published when the server
/// automatically retries a failed LLM call.
public struct ChatStreamRetry: Codable, Hashable, Sendable {
    /// The 1-indexed retry attempt number.
    public var attempt: Int
    /// The backoff delay in milliseconds before the retry.
    public var delayMS: Int64
    /// The normalized error message from the failed attempt.
    public var error: String
    /// Classifies the retry reason for consistent client rendering.
    public var kind: ChatErrorKind?
    /// The upstream model provider when known.
    public var provider: String?
    /// The best-effort upstream HTTP status code.
    public var statusCode: Int?
    /// The timestamp when the retry will be attempted.
    public var retryingAt: Timestamp

    public init(
        attempt: Int,
        delayMS: Int64,
        error: String,
        kind: ChatErrorKind? = nil,
        provider: String? = nil,
        statusCode: Int? = nil,
        retryingAt: Timestamp
    ) {
        self.attempt = attempt
        self.delayMS = delayMS
        self.error = error
        self.kind = kind
        self.provider = provider
        self.statusCode = statusCode
        self.retryingAt = retryingAt
    }

    enum CodingKeys: String, CodingKey {
        case attempt
        case delayMS = "delay_ms"
        case error, kind, provider
        case statusCode = "status_code"
        case retryingAt = "retrying_at"
    }
}

/// `ChatStreamActionRequired`: the payload of an action_required stream event.
public struct ChatStreamActionRequired: Codable, Hashable, Sendable {
    public var toolCalls: [ChatStreamToolCall]

    public init(toolCalls: [ChatStreamToolCall]) {
        self.toolCalls = toolCalls
    }

    enum CodingKeys: String, CodingKey {
        case toolCalls = "tool_calls"
    }
}
