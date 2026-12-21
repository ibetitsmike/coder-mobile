import Foundation

/// `ChatInputPartType`: the kind of one composer input part
/// (`ChatInputPart.type`).
public enum ChatInputPartType: WireEnum {
    case text
    case file
    case fileReference
    case workspaceFileReference
    case skillInvocation
    case unknown(String)

    public static let knownCases: [ChatInputPartType] = [
        .text, .file, .fileReference, .workspaceFileReference, .skillInvocation,
    ]

    public var rawValue: String {
        switch self {
        case .text: "text"
        case .file: "file"
        case .fileReference: "file-reference"
        case .workspaceFileReference: "workspace-file-reference"
        case .skillInvocation: "skill-invocation"
        case .unknown(let value): value
        }
    }
}

/// `ChatInputPart`: a single user input part for creating a chat. A part's
/// payload fields are set only for its own type, so encoding omits every nil
/// field and a golden body carries just the keys its type needs.
public struct ChatInputPart: Codable, Hashable, Sendable {
    public var type: ChatInputPartType
    public var text: String?
    public var fileID: String?
    /// Only set when `type` is `fileReference`.
    public var fileName: String?
    public var startLine: Int?
    public var endLine: Int?
    /// The code content from the diff that was commented on.
    public var content: String?
    /// Only set when `type` is `workspaceFileReference`.
    public var workspaceFilePath: String?
    public var workspaceFileName: String?
    public var workspaceFileSize: Int64?
    public var workspaceFileMediaType: String?
    /// The workspace the file was uploaded to, as returned by the upload
    /// endpoint. It must match the chat's currently bound workspace.
    public var workspaceFileWorkspaceID: String?
    /// Only set when `type` is `skillInvocation`. The server loads the skill
    /// as the chat owner when the message is sent.
    public var skillSource: ChatSkillSource?
    public var skillName: String?

    public init(
        type: ChatInputPartType,
        text: String? = nil,
        fileID: String? = nil,
        fileName: String? = nil,
        startLine: Int? = nil,
        endLine: Int? = nil,
        content: String? = nil,
        workspaceFilePath: String? = nil,
        workspaceFileName: String? = nil,
        workspaceFileSize: Int64? = nil,
        workspaceFileMediaType: String? = nil,
        workspaceFileWorkspaceID: String? = nil,
        skillSource: ChatSkillSource? = nil,
        skillName: String? = nil
    ) {
        self.type = type
        self.text = text
        self.fileID = fileID
        self.fileName = fileName
        self.startLine = startLine
        self.endLine = endLine
        self.content = content
        self.workspaceFilePath = workspaceFilePath
        self.workspaceFileName = workspaceFileName
        self.workspaceFileSize = workspaceFileSize
        self.workspaceFileMediaType = workspaceFileMediaType
        self.workspaceFileWorkspaceID = workspaceFileWorkspaceID
        self.skillSource = skillSource
        self.skillName = skillName
    }

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case fileID = "file_id"
        case fileName = "file_name"
        case startLine = "start_line"
        case endLine = "end_line"
        case content
        case workspaceFilePath = "workspace_file_path"
        case workspaceFileName = "workspace_file_name"
        case workspaceFileSize = "workspace_file_size"
        case workspaceFileMediaType = "workspace_file_media_type"
        case workspaceFileWorkspaceID = "workspace_file_workspace_id"
        case skillSource = "skill_source"
        case skillName = "skill_name"
    }

    public static func text(_ text: String) -> ChatInputPart {
        ChatInputPart(type: .text, text: text)
    }

    public static func file(fileID: String) -> ChatInputPart {
        ChatInputPart(type: .file, fileID: fileID)
    }

    public static func fileReference(
        fileName: String,
        startLine: Int?,
        endLine: Int?,
        content: String?
    ) -> ChatInputPart {
        ChatInputPart(
            type: .fileReference,
            fileName: fileName,
            startLine: startLine,
            endLine: endLine,
            content: content
        )
    }

    public static func workspaceFileReference(
        path: String,
        name: String,
        size: Int64,
        mediaType: String?,
        workspaceID: String
    ) -> ChatInputPart {
        ChatInputPart(
            type: .workspaceFileReference,
            workspaceFilePath: path,
            workspaceFileName: name,
            workspaceFileSize: size,
            workspaceFileMediaType: mediaType,
            workspaceFileWorkspaceID: workspaceID
        )
    }

    public static func skillInvocation(source: ChatSkillSource, name: String) -> ChatInputPart {
        ChatInputPart(type: .skillInvocation, skillSource: source, skillName: name)
    }
}

/// `CreateChatMessageRequest`: adds a message to a chat. Nil fields are
/// omitted on the wire, so an absent key means no change server side.
public struct CreateChatMessageRequest: Encodable, Hashable, Sendable {
    public var content: [ChatInputPart]
    public var modelConfigID: String?
    public var mcpServerIDs: [String]?
    /// "steer" is the default; "queue" delivers after the active turn ends.
    public var busyBehavior: ChatBusyBehavior?
    /// "plan" enables plan mode; "" clears it; nil leaves it unchanged.
    public var planMode: String?
    public var reasoningEffort: String?

    public init(
        content: [ChatInputPart],
        modelConfigID: String? = nil,
        mcpServerIDs: [String]? = nil,
        busyBehavior: ChatBusyBehavior? = nil,
        planMode: String? = nil,
        reasoningEffort: String? = nil
    ) {
        self.content = content
        self.modelConfigID = modelConfigID
        self.mcpServerIDs = mcpServerIDs
        self.busyBehavior = busyBehavior
        self.planMode = planMode
        self.reasoningEffort = reasoningEffort
    }

    enum CodingKeys: String, CodingKey {
        case content
        case modelConfigID = "model_config_id"
        case mcpServerIDs = "mcp_server_ids"
        case busyBehavior = "busy_behavior"
        case planMode = "plan_mode"
        case reasoningEffort = "reasoning_effort"
    }
}

/// The IDs a send's reply names (`CreateChatMessageResponse`): the message it
/// stored, or the row it queued. Only the IDs are read, so a reply whose
/// message holds parts this app cannot decode still names them.
public struct CreateChatMessageResponse: Decodable, Hashable, Sendable {
    public var messageID: Int64?
    public var queuedMessageID: Int64?

    public init(messageID: Int64? = nil, queuedMessageID: Int64? = nil) {
        self.messageID = messageID
        self.queuedMessageID = queuedMessageID
    }

    private struct Identified: Decodable {
        var id: Int64
    }

    enum CodingKeys: String, CodingKey {
        case message
        case queuedMessage = "queued_message"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messageID = try container.decodeIfPresent(Identified.self, forKey: .message)?.id
        queuedMessageID = try container.decodeIfPresent(Identified.self, forKey: .queuedMessage)?.id
    }
}

/// `EditChatMessageRequest`: replaces a user message and reruns its turn.
public struct EditChatMessageRequest: Encodable, Hashable, Sendable {
    public var content: [ChatInputPart]
    /// When set, overrides the model for the replacement turn; nil preserves
    /// the original message's model.
    public var modelConfigID: String?
    public var reasoningEffort: String?
    /// When set, replaces the chat's MCP server selection; nil preserves it.
    public var mcpServerIDs: [String]?

    public init(
        content: [ChatInputPart],
        modelConfigID: String? = nil,
        reasoningEffort: String? = nil,
        mcpServerIDs: [String]? = nil
    ) {
        self.content = content
        self.modelConfigID = modelConfigID
        self.reasoningEffort = reasoningEffort
        self.mcpServerIDs = mcpServerIDs
    }

    enum CodingKeys: String, CodingKey {
        case content
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
        case mcpServerIDs = "mcp_server_ids"
    }
}

/// `EditChatQueuedMessageRequest`: edits a queued message. Omitted fields are
/// left unchanged; a request with no fields is rejected.
public struct EditChatQueuedMessageRequest: Encodable, Hashable, Sendable {
    /// Replaces the queued content. An empty array is rejected.
    public var content: [ChatInputPart]?
    /// Both require `content`; sending either without it returns 400.
    public var modelConfigID: String?
    public var reasoningEffort: String?
    /// Begins (true) or ends (false) an edit of the message.
    public var editing: Bool?

    public init(
        content: [ChatInputPart]? = nil,
        modelConfigID: String? = nil,
        reasoningEffort: String? = nil,
        editing: Bool? = nil
    ) {
        self.content = content
        self.modelConfigID = modelConfigID
        self.reasoningEffort = reasoningEffort
        self.editing = editing
    }

    enum CodingKeys: String, CodingKey {
        case content
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
        case editing
    }
}

/// `UpdateChatRequest`: updates a chat's metadata.
public struct UpdateChatRequest: Encodable, Hashable, Sendable {
    /// Stored as the user title even when its text is unchanged, so a
    /// generated title never replaces it afterwards.
    public var title: String?
    public var archived: Bool?
    public var workspaceID: String?
    /// uuid.Nil (the all-zero UUID) removes the chat from its project.
    public var projectID: String?
    /// 0 unpins the chat; above 0 pins it at that position.
    public var pinOrder: Int?
    /// Marks the chat read (true) or unread (false); nil leaves it unchanged.
    public var read: Bool?
    /// "plan" enables plan mode; "" clears it; nil leaves it unchanged.
    public var planMode: String?

    public init(
        title: String? = nil,
        archived: Bool? = nil,
        workspaceID: String? = nil,
        projectID: String? = nil,
        pinOrder: Int? = nil,
        read: Bool? = nil,
        planMode: String? = nil
    ) {
        self.title = title
        self.archived = archived
        self.workspaceID = workspaceID
        self.projectID = projectID
        self.pinOrder = pinOrder
        self.read = read
        self.planMode = planMode
    }

    enum CodingKeys: String, CodingKey {
        case title
        case archived
        case workspaceID = "workspace_id"
        case projectID = "project_id"
        case pinOrder = "pin_order"
        case read
        case planMode = "plan_mode"
    }
}

/// `ChatPrompt`: one user-authored prompt in a chat, returned by
/// GET /api/v2/chats/{chat}/prompts.
public struct ChatPrompt: Decodable, Hashable, Sendable, Identifiable {
    public var id: Int64
    /// The concatenated text payload of the underlying chat message; non-text
    /// parts (tool calls, files, attachments) are omitted by the server.
    public var text: String
}

/// `ChatPromptsResponse`: prompts newest first, so the client can index
/// directly into the slice for up/down arrow history cycling.
public struct ChatPromptsResponse: Decodable, Hashable, Sendable {
    public var prompts: [ChatPrompt]
}

/// `UploadChatFileResponse`: the ID of a file uploaded to the chat's
/// organization-scoped file store.
public struct UploadChatFileResponse: Decodable, Hashable, Sendable {
    public var id: String
}

/// `UploadChatWorkspaceFileResponse`: describes a file uploaded to a chat's
/// workspace filesystem.
public struct UploadChatWorkspaceFileResponse: Decodable, Hashable, Sendable {
    /// The absolute path of the file on the workspace.
    public var path: String
    /// The final basename of the uploaded file.
    public var name: String
    /// The number of bytes written to the workspace.
    public var size: Int64
    /// The client-declared content type for display.
    public var mediaType: String
    /// The workspace whose filesystem received the bytes. Message parts
    /// referencing this upload must carry it.
    public var workspaceID: String

    enum CodingKeys: String, CodingKey {
        case path
        case name
        case size
        case mediaType = "media_type"
        case workspaceID = "workspace_id"
    }
}