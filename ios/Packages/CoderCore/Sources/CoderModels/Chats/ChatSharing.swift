import Foundation

/// `ChatRole`. The empty string maps to `.none`.
public enum ChatRole: WireEnum {
    case none
    case read
    case unknown(String)

    public static let knownCases: [ChatRole] = [.none, .read]

    public var rawValue: String {
        switch self {
        case .none: ""
        case .read: "read"
        case .unknown(let value): value
        }
    }
}

/// `ChatUser` (`ChatUser extends MinimalUser`), flattened.
public struct ChatUser: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var role: ChatRole

    public init(
        id: String,
        username: String,
        name: String? = nil,
        avatarURL: String? = nil,
        role: ChatRole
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

/// `ChatGroup` (`ChatGroup extends Group`): the group fields plus the chat
/// role. Swift structs cannot inherit, so the fields are repeated.
public struct ChatGroup: Codable, Hashable, Sendable, Identifiable {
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
    public var role: ChatRole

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
        role: ChatRole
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

/// `ChatACL`: who can see a chat and in what role.
public struct ChatACL: Codable, Hashable, Sendable {
    public var users: [ChatUser]
    public var groups: [ChatGroup]

    public init(users: [ChatUser], groups: [ChatGroup]) {
        self.users = users
        self.groups = groups
    }
}

/// `UpdateChatACL`: grants or replaces per-user and per-group chat roles.
/// Nil dictionaries are omitted on the wire, so an absent key means no change.
public struct UpdateChatACL: Encodable, Hashable, Sendable {
    public var userRoles: [String: ChatRole]?
    public var groupRoles: [String: ChatRole]?

    public init(userRoles: [String: ChatRole]? = nil, groupRoles: [String: ChatRole]? = nil) {
        self.userRoles = userRoles
        self.groupRoles = groupRoles
    }

    enum CodingKeys: String, CodingKey {
        case userRoles = "user_roles"
        case groupRoles = "group_roles"
    }
}

/// `ProposeChatTitleResponse`: a model-generated title for a chat.
public struct ProposeChatTitleResponse: Decodable, Hashable, Sendable {
    public var title: String
}