import Foundation

/// `ChatMessagesResponse`: one page of a chat's messages plus its queued
/// messages.
public struct ChatMessagesResponse: Codable, Hashable, Sendable {
    public var messages: [ChatMessage]
    /// Queued messages in delivery order: steer messages first, then queue
    /// messages.
    public var queuedMessages: [ChatQueuedMessage]
    public var hasMore: Bool
    /// ID of the user prompt that starts the turn containing the page's oldest
    /// message. Omitted for after_id-only polls.
    public var turnStartID: Int64?
    /// The chat's snapshot version, present only when the request had neither
    /// before_id nor after_id.
    public var snapshotVersion: Int?

    public init(
        messages: [ChatMessage],
        queuedMessages: [ChatQueuedMessage],
        hasMore: Bool,
        turnStartID: Int64? = nil,
        snapshotVersion: Int? = nil
    ) {
        self.messages = messages
        self.queuedMessages = queuedMessages
        self.hasMore = hasMore
        self.turnStartID = turnStartID
        self.snapshotVersion = snapshotVersion
    }

    enum CodingKeys: String, CodingKey {
        case messages
        case queuedMessages = "queued_messages"
        case hasMore = "has_more"
        case turnStartID = "turn_start_id"
        case snapshotVersion = "snapshot_version"
    }
}

/// `ChatQueuedMessage`: a queued message waiting to be processed.
public struct ChatQueuedMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var chatID: String
    public var modelConfigID: String?
    public var content: [ChatMessagePart]
    /// The lane of the message: steer goes in before the next model call,
    /// queue after the turn ends.
    public var busyBehavior: ChatBusyBehavior
    public var createdAt: Timestamp
    public var reasoningEffort: String?
    /// Set while the owner edits the message; messages behind it wait.
    public var editingSince: Timestamp?

    public init(
        id: Int64,
        chatID: String,
        modelConfigID: String? = nil,
        content: [ChatMessagePart],
        busyBehavior: ChatBusyBehavior,
        createdAt: Timestamp,
        reasoningEffort: String? = nil,
        editingSince: Timestamp? = nil
    ) {
        self.id = id
        self.chatID = chatID
        self.modelConfigID = modelConfigID
        self.content = content
        self.busyBehavior = busyBehavior
        self.createdAt = createdAt
        self.reasoningEffort = reasoningEffort
        self.editingSince = editingSince
    }

    enum CodingKeys: String, CodingKey {
        case id
        case chatID = "chat_id"
        case modelConfigID = "model_config_id"
        case content
        case busyBehavior = "busy_behavior"
        case createdAt = "created_at"
        case reasoningEffort = "reasoning_effort"
        case editingSince = "editing_since"
    }
}

/// `ChatBusyBehavior`: the lane of a queued message.
public enum ChatBusyBehavior: WireEnum {
    case queue
    case steer
    case unknown(String)

    public static let knownCases: [ChatBusyBehavior] = [.queue, .steer]

    public var rawValue: String {
        switch self {
        case .queue: "queue"
        case .steer: "steer"
        case .unknown(let value): value
        }
    }
}