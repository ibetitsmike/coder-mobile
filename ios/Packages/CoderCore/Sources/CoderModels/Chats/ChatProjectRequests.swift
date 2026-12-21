import Foundation

// Mirrors codersdk/chats.go project request and sharing types
// (`site/src/api/typesGenerated.ts` `CreateChatProjectRequest`,
// `UpdateChatProjectRequest`, `ChatProjectInstructions`,
// `UpdateChatProjectInstructionsRequest`, `ChatProjectACL`,
// `ChatProjectUser`, `ChatProjectGroup`, `UpdateChatProjectACL`,
// `ReorderChatProjectPinsRequest`).

/// `ChatProjectRole`: a principal's role in a project ACL. The empty string
/// (`codersdk.ChatProjectRoleDeleted`) removes the principal.
public enum ChatProjectRole: WireEnum {
    case none
    case use
    case admin
    case unknown(String)

    public static let knownCases: [ChatProjectRole] = [.none, .use, .admin]

    public var rawValue: String {
        switch self {
        case .none: ""
        case .use: "use"
        case .admin: "admin"
        case .unknown(let value): value
        }
    }
}

/// `MinimalUser` (`codersdk/users.go`): the user fields project ACLs and
/// instructions carry.
public struct MinimalUser: Codable, Hashable, Sendable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?

    public init(id: String, username: String, name: String? = nil, avatarURL: String? = nil) {
        self.id = id
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
    }

    enum CodingKeys: String, CodingKey {
        case id, username, name
        case avatarURL = "avatar_url"
    }
}

/// `ChatProjectUser` (`ChatProjectUser extends MinimalUser`), flattened.
public struct ChatProjectUser: Codable, Hashable, Sendable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var role: ChatProjectRole

    public init(
        id: String, username: String, name: String? = nil, avatarURL: String? = nil, role: ChatProjectRole
    ) {
        self.id = id
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
        self.role = role
    }

    enum CodingKeys: String, CodingKey {
        case id, username, name
        case avatarURL = "avatar_url"
        case role
    }
}

/// `ChatProjectGroup` (`ChatProjectGroup extends Group`), flattened.
public struct ChatProjectGroup: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var displayName: String
    public var organizationID: String
    public var members: [ReducedUser]
    public var totalMemberCount: Int
    public var avatarURL: String
    public var quotaAllowance: Int
    public var source: GroupSource
    public var organizationName: String
    public var organizationDisplayName: String
    public var role: ChatProjectRole

    public init(
        id: String,
        name: String,
        displayName: String,
        organizationID: String,
        members: [ReducedUser],
        totalMemberCount: Int,
        avatarURL: String,
        quotaAllowance: Int,
        source: GroupSource,
        organizationName: String,
        organizationDisplayName: String,
        role: ChatProjectRole
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.organizationID = organizationID
        self.members = members
        self.totalMemberCount = totalMemberCount
        self.avatarURL = avatarURL
        self.quotaAllowance = quotaAllowance
        self.source = source
        self.organizationName = organizationName
        self.organizationDisplayName = organizationDisplayName
        self.role = role
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case displayName = "display_name"
        case organizationID = "organization_id"
        case members
        case totalMemberCount = "total_member_count"
        case avatarURL = "avatar_url"
        case quotaAllowance = "quota_allowance"
        case source
        case organizationName = "organization_name"
        case organizationDisplayName = "organization_display_name"
        case role
    }
}

/// `ChatProjectACL`: who a chat project is shared with and who owns it.
/// The Everyone group's ID is the organization ID; the owner is never
/// listed in `users`.
public struct ChatProjectACL: Codable, Hashable, Sendable {
    public var owner: MinimalUser
    public var users: [ChatProjectUser]
    public var groups: [ChatProjectGroup]

    public init(owner: MinimalUser, users: [ChatProjectUser], groups: [ChatProjectGroup]) {
        self.owner = owner
        self.users = users
        self.groups = groups
    }
}

/// `ChatProjectInstructions`: instructions added to the system prompt of
/// every chat in a project. A project without instructions has an empty
/// `instructions` and nil `updatedBy` and `updatedAt`.
public struct ChatProjectInstructions: Codable, Hashable, Sendable {
    public var projectID: String
    public var instructions: String
    /// The user who last changed the instructions; nil when they are unset
    /// or the user was deleted.
    public var updatedBy: MinimalUser?
    public var updatedAt: Timestamp?

    public init(projectID: String, instructions: String, updatedBy: MinimalUser? = nil, updatedAt: Timestamp? = nil) {
        self.projectID = projectID
        self.instructions = instructions
        self.updatedBy = updatedBy
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case instructions
        case updatedBy = "updated_by"
        case updatedAt = "updated_at"
    }
}

/// `CreateChatProjectRequest`: creates a chat project in the organization
/// named by the route. Optional fields are omitted when nil.
public struct CreateChatProjectRequest: Codable, Hashable, Sendable {
    public var name: String
    public var description: String
    public var icon: String?
    /// Restricts the project's chats to `templateIDs`.
    public var limitTemplates: Bool?
    /// Attached to the new project.
    public var templateIDs: [String]?
    /// Must name one of `templateIDs`.
    public var defaultTemplate: ChatProjectDefaultTemplate?

    public init(
        name: String,
        description: String,
        icon: String? = nil,
        limitTemplates: Bool? = nil,
        templateIDs: [String]? = nil,
        defaultTemplate: ChatProjectDefaultTemplate? = nil
    ) {
        self.name = name
        self.description = description
        self.icon = icon
        self.limitTemplates = limitTemplates
        self.templateIDs = templateIDs
        self.defaultTemplate = defaultTemplate
    }

    enum CodingKeys: String, CodingKey {
        case name, description, icon
        case limitTemplates = "limit_templates"
        case templateIDs = "template_ids"
        case defaultTemplate = "default_template"
    }
}

/// `UpdateChatProjectRequest`. Templates are attached and detached one at a
/// time with the attach and detach template endpoints, so a caller never
/// replaces attachments they cannot see. Optional fields are omitted when nil.
public struct UpdateChatProjectRequest: Codable, Hashable, Sendable {
    public var name: String?
    public var description: String?
    public var icon: String?
    public var limitTemplates: Bool?
    /// Replaces the default template, preset, and parameters as a whole
    /// when set. A zero template ID clears them.
    public var defaultTemplate: ChatProjectDefaultTemplate?

    public init(
        name: String? = nil,
        description: String? = nil,
        icon: String? = nil,
        limitTemplates: Bool? = nil,
        defaultTemplate: ChatProjectDefaultTemplate? = nil
    ) {
        self.name = name
        self.description = description
        self.icon = icon
        self.limitTemplates = limitTemplates
        self.defaultTemplate = defaultTemplate
    }

    enum CodingKeys: String, CodingKey {
        case name, description, icon
        case limitTemplates = "limit_templates"
        case defaultTemplate = "default_template"
    }
}

/// `UpdateChatProjectInstructionsRequest` sets a project's instructions.
/// Use the delete instructions endpoint to clear them.
public struct UpdateChatProjectInstructionsRequest: Codable, Hashable, Sendable {
    public var instructions: String

    public init(instructions: String) {
        self.instructions = instructions
    }
}

/// `UpdateChatProjectACL` changes only the listed principals. Nil
/// dictionaries are omitted on the wire, so an absent key means no change;
/// the `.none` role removes an entry.
public struct UpdateChatProjectACL: Codable, Hashable, Sendable {
    public var userRoles: [String: ChatProjectRole]?
    public var groupRoles: [String: ChatProjectRole]?

    public init(userRoles: [String: ChatProjectRole]? = nil, groupRoles: [String: ChatProjectRole]? = nil) {
        self.userRoles = userRoles
        self.groupRoles = groupRoles
    }

    enum CodingKeys: String, CodingKey {
        case userRoles = "user_roles"
        case groupRoles = "group_roles"
    }
}
/// `ReorderChatProjectPinsRequest` orders the caller's pinned projects.
/// Pinned projects it leaves out follow in their current order; unpinned
/// IDs are ignored.
public struct ReorderChatProjectPinsRequest: Codable, Hashable, Sendable {
    public var projectIDs: [String]

    public init(projectIDs: [String]) {
        self.projectIDs = projectIDs
    }

    enum CodingKeys: String, CodingKey {
        case projectIDs = "project_ids"
    }
}
