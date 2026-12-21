import Foundation

/// `ChatAttachment` (`reference/types/agents.ts:207-216`): a file part of a
/// chat message, from `GET /api/v2/chats/{chat}/attachments`. The wire
/// `ChatAttachmentFile` has the shape of a `file` message part.
public struct ChatAttachment: Codable, Hashable, Sendable {
    public var messageID: Int64
    /// The part's position in the content the messages endpoint returns.
    public var partIndex: Int
    public var role: ChatMessageRole
    public var createdBy: String?
    public var file: ChatFilePart

    public init(messageID: Int64, partIndex: Int, role: ChatMessageRole, file: ChatFilePart, createdBy: String? = nil) {
        self.messageID = messageID
        self.partIndex = partIndex
        self.role = role
        self.createdBy = createdBy
        self.file = file
    }

    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case partIndex = "part_index"
        case role
        case createdBy = "created_by"
        case file
    }
}

/// `ChatAttachmentsResponse` (`reference/types/agents.ts:279-281`), newest
/// first.
public struct ChatAttachmentsResponse: Codable, Hashable, Sendable {
    public var attachments: [ChatAttachment]

    public init(attachments: [ChatAttachment]) {
        self.attachments = attachments
    }
}
