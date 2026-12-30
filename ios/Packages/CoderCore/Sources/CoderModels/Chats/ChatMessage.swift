import Foundation

/// `ChatMessage`: one message in a chat. Message IDs are 64-bit integers
/// (`codersdk/chats.go:495`).
public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var chatID: String
    public var createdBy: String?
    public var modelConfigID: String?
    public var createdAt: Timestamp
    public var role: ChatMessageRole
    public var content: [ChatMessagePart]?
    public var usage: ChatMessageUsage?
    public var queuedMessageID: Int64?

    public init(
        id: Int64,
        chatID: String,
        createdBy: String? = nil,
        modelConfigID: String? = nil,
        createdAt: Timestamp,
        role: ChatMessageRole,
        content: [ChatMessagePart]? = nil,
        usage: ChatMessageUsage? = nil,
        queuedMessageID: Int64? = nil
    ) {
        self.id = id
        self.chatID = chatID
        self.createdBy = createdBy
        self.modelConfigID = modelConfigID
        self.createdAt = createdAt
        self.role = role
        self.content = content
        self.usage = usage
        self.queuedMessageID = queuedMessageID
    }

    enum CodingKeys: String, CodingKey {
        case id
        case chatID = "chat_id"
        case createdBy = "created_by"
        case modelConfigID = "model_config_id"
        case createdAt = "created_at"
        case role, content, usage
        case queuedMessageID = "queued_message_id"
    }
}

/// `ChatMessageUsage`: token usage for one message. `reasoningTokens` is
/// already included in `outputTokens`.
public struct ChatMessageUsage: Codable, Hashable, Sendable {
    public var inputTokens: Int64?
    public var outputTokens: Int64?
    public var totalTokens: Int64?
    public var reasoningTokens: Int64?
    public var cacheCreationTokens: Int64?
    public var cacheReadTokens: Int64?
    public var contextLimit: Int64?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case totalTokens = "total_tokens"
        case reasoningTokens = "reasoning_tokens"
        case cacheCreationTokens = "cache_creation_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case contextLimit = "context_limit"
    }
}

public enum ChatMessageRole: WireEnum {
    case assistant
    case system
    case tool
    case user
    case unknown(String)

    public static let knownCases: [ChatMessageRole] = [.assistant, .system, .tool, .user]

    public var rawValue: String {
        switch self {
        case .assistant: "assistant"
        case .system: "system"
        case .tool: "tool"
        case .user: "user"
        case .unknown(let value): value
        }
    }
}

/// `ChatMessagePartType`, the `type` discriminator of a message part.
public enum ChatMessagePartType: WireEnum {
    case contextFile
    case file
    case fileReference
    case hookContext
    case hookNotice
    case reasoning
    case skill
    case skillInvocation
    case source
    case text
    case toolCall
    case toolResult
    case workspaceFileReference
    case unknown(String)

    public static let knownCases: [ChatMessagePartType] = [
        .contextFile, .file, .fileReference, .hookContext, .hookNotice, .reasoning, .skill,
        .skillInvocation, .source, .text, .toolCall, .toolResult, .workspaceFileReference,
    ]

    public var rawValue: String {
        switch self {
        case .contextFile: "context-file"
        case .file: "file"
        case .fileReference: "file-reference"
        case .hookContext: "hook-context"
        case .hookNotice: "hook-notice"
        case .reasoning: "reasoning"
        case .skill: "skill"
        case .skillInvocation: "skill-invocation"
        case .source: "source"
        case .text: "text"
        case .toolCall: "tool-call"
        case .toolResult: "tool-result"
        case .workspaceFileReference: "workspace-file-reference"
        case .unknown(let value): value
        }
    }
}

/// `ChatMessagePart`, a discriminated union on `type`.
///
/// A part whose `type` this build does not model decodes as `.unknown`, which
/// keeps the raw object so the UI can render a generic fallback and the
/// payload round-trips unchanged.
public enum ChatMessagePart: Hashable, Sendable {
    case text(ChatTextPart)
    case reasoning(ChatReasoningPart)
    case toolCall(ChatToolCallPart)
    case toolResult(ChatToolResultPart)
    case source(ChatSourcePart)
    case file(ChatFilePart)
    case fileReference(ChatFileReferencePart)
    case contextFile(ChatContextFilePart)
    case skill(ChatSkillPart)
    case skillInvocation(ChatSkillInvocationPart)
    case workspaceFileReference(ChatWorkspaceFileReferencePart)
    case hookNotice(ChatHookNoticePart)
    case unknown(type: String, raw: JSONValue)

    public var type: ChatMessagePartType {
        switch self {
        case .text: .text
        case .reasoning: .reasoning
        case .toolCall: .toolCall
        case .toolResult: .toolResult
        case .source: .source
        case .file: .file
        case .fileReference: .fileReference
        case .contextFile: .contextFile
        case .skill: .skill
        case .skillInvocation: .skillInvocation
        case .workspaceFileReference: .workspaceFileReference
        case .hookNotice: .hookNotice
        case .unknown(let type, _): .wireValue(type)
        }
    }
}

extension ChatMessagePart: Codable {
    private enum DiscriminatorKey: String, CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: DiscriminatorKey.self)
        let type = try container.decode(String.self, forKey: .type)
        switch ChatMessagePartType.wireValue(type) {
        case .text: self = .text(try ChatTextPart(from: decoder))
        case .reasoning: self = .reasoning(try ChatReasoningPart(from: decoder))
        case .toolCall: self = .toolCall(try ChatToolCallPart(from: decoder))
        case .toolResult: self = .toolResult(try ChatToolResultPart(from: decoder))
        case .source: self = .source(try ChatSourcePart(from: decoder))
        case .file: self = .file(try ChatFilePart(from: decoder))
        case .fileReference: self = .fileReference(try ChatFileReferencePart(from: decoder))
        case .contextFile: self = .contextFile(try ChatContextFilePart(from: decoder))
        case .skill: self = .skill(try ChatSkillPart(from: decoder))
        case .skillInvocation: self = .skillInvocation(try ChatSkillInvocationPart(from: decoder))
        case .workspaceFileReference:
            self = .workspaceFileReference(try ChatWorkspaceFileReferencePart(from: decoder))
        case .hookNotice: self = .hookNotice(try ChatHookNoticePart(from: decoder))
        default: self = .unknown(type: type, raw: try JSONValue(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .text(let part): try part.encode(to: encoder)
        case .reasoning(let part): try part.encode(to: encoder)
        case .toolCall(let part): try part.encode(to: encoder)
        case .toolResult(let part): try part.encode(to: encoder)
        case .source(let part): try part.encode(to: encoder)
        case .file(let part): try part.encode(to: encoder)
        case .fileReference(let part): try part.encode(to: encoder)
        case .contextFile(let part): try part.encode(to: encoder)
        case .skill(let part): try part.encode(to: encoder)
        case .skillInvocation(let part): try part.encode(to: encoder)
        case .workspaceFileReference(let part): try part.encode(to: encoder)
        case .hookNotice(let part): try part.encode(to: encoder)
        case .unknown(_, let raw): try raw.encode(to: encoder)
        }
    }
}

/// `ChatTextPart` (`type: "text"`).
public struct ChatTextPart: Codable, Hashable, Sendable {
    public var type: String = "text"
    public var text: String
    public var narration: Bool?
    /// Who wrote the text: absent or "user" for the user.
    public var origin: String?

    public init(text: String, narration: Bool? = nil, origin: String? = nil) {
        self.text = text
        self.narration = narration
        self.origin = origin
    }
}

/// `ChatReasoningPart` (`type: "reasoning"`).
public struct ChatReasoningPart: Codable, Hashable, Sendable {
    public var type: String = "reasoning"
    public var text: String
    public var createdAt: Timestamp?
    public var completedAt: Timestamp?

    public init(text: String, createdAt: Timestamp? = nil, completedAt: Timestamp? = nil) {
        self.text = text
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    enum CodingKeys: String, CodingKey {
        case type, text
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }
}
