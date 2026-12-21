import Foundation

// Mirrors codersdk/chats.go project types (reference/types/agents.ts
// lines 1560-1700).

/// `ChatProject`: a folder that groups chats and can pin their templates.
public struct ChatProject: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var organizationID: String
    public var ownerID: String
    /// A display label, not unique; `id` identifies the project.
    public var name: String
    public var description: String
    /// A URL, typically an emoji image under /emojis, or empty for the
    /// default folder glyph.
    public var icon: String
    public var limitTemplates: Bool
    public var templates: [ChatProjectTemplate]
    public var hiddenTemplateCount: Int
    public var defaultTemplate: ChatProjectDefaultTemplate?
    /// Users the project is shared with. Servers older than the pins
    /// (coder/coder#32025) omit the three sharing fields.
    public var memberCount: Int
    public var groupCount: Int
    public var sharedWithEveryone: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var permissions: ChatProjectPermissions

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case ownerID = "owner_id"
        case name, description, icon
        case limitTemplates = "limit_templates"
        case templates
        case hiddenTemplateCount = "hidden_template_count"
        case defaultTemplate = "default_template"
        case memberCount = "member_count"
        case groupCount = "group_count"
        case sharedWithEveryone = "shared_with_everyone"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case permissions
    }
}

extension ChatProject {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        organizationID = try container.decode(String.self, forKey: .organizationID)
        ownerID = try container.decode(String.self, forKey: .ownerID)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decode(String.self, forKey: .description)
        icon = try container.decode(String.self, forKey: .icon)
        limitTemplates = try container.decode(Bool.self, forKey: .limitTemplates)
        templates = try container.decode([ChatProjectTemplate].self, forKey: .templates)
        hiddenTemplateCount = try container.decode(Int.self, forKey: .hiddenTemplateCount)
        defaultTemplate = try container.decodeIfPresent(ChatProjectDefaultTemplate.self, forKey: .defaultTemplate)
        memberCount = try container.decodeIfPresent(Int.self, forKey: .memberCount) ?? 0
        groupCount = try container.decodeIfPresent(Int.self, forKey: .groupCount) ?? 0
        sharedWithEveryone = try container.decodeIfPresent(Bool.self, forKey: .sharedWithEveryone) ?? false
        createdAt = try container.decode(Timestamp.self, forKey: .createdAt)
        updatedAt = try container.decode(Timestamp.self, forKey: .updatedAt)
        permissions = try container.decode(ChatProjectPermissions.self, forKey: .permissions)
    }
}

/// `ChatProjectSummary`: the caller's own activity in a project and its
/// pin (`GET /api/experimental/chats/projects/summaries`).
public struct ChatProjectSummary: Codable, Hashable, Sendable, Identifiable {
    public var projectID: String
    public var pinned: Bool
    /// 0 when unpinned; pinned projects sort lowest first, with gaps.
    public var pinOrder: Int
    public var ownChatCount: Int
    public var ownUnreadCount: Int
    public var ownRunning: Bool
    /// A chat requires action, failed, or is paused.
    public var ownNeedsAttention: Bool
    public var lastActivityAt: Timestamp?
    public var id: String { projectID }

    public init(
        projectID: String, pinned: Bool = false, pinOrder: Int = 0, ownChatCount: Int = 0, ownUnreadCount: Int = 0,
        ownRunning: Bool = false, ownNeedsAttention: Bool = false, lastActivityAt: Timestamp? = nil
    ) {
        self.projectID = projectID
        self.pinned = pinned
        self.pinOrder = pinOrder
        self.ownChatCount = ownChatCount
        self.ownUnreadCount = ownUnreadCount
        self.ownRunning = ownRunning
        self.ownNeedsAttention = ownNeedsAttention
        self.lastActivityAt = lastActivityAt
    }

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case pinned
        case pinOrder = "pin_order"
        case ownChatCount = "own_chat_count"
        case ownUnreadCount = "own_unread_count"
        case ownRunning = "own_running"
        case ownNeedsAttention = "own_needs_attention"
        case lastActivityAt = "last_activity_at"
    }
}

/// `ChatProjectPermissions`: the actions the caller may take on a project.
public struct ChatProjectPermissions: Codable, Hashable, Sendable {
    public var update: Bool
    public var delete: Bool
    public var share: Bool
}

/// `ChatProjectTemplate`: a workspace template attached to a chat project.
public struct ChatProjectTemplate: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var displayName: String
    public var icon: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case displayName = "display_name"
        case icon
    }
}

/// `ChatProjectDefaultTemplate`: the attached template a project recommends,
/// with the preset or parameter values to create workspaces from it.
public struct ChatProjectDefaultTemplate: Codable, Hashable, Sendable {
    public var templateID: String
    public var presetID: String?
    public var parameters: [String: String]?

    enum CodingKeys: String, CodingKey {
        case templateID = "template_id"
        case presetID = "preset_id"
        case parameters
    }
}