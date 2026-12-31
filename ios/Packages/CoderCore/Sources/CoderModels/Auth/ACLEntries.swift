import Foundation

/// A user in an access list with its role (`ChatUser`, `WorkspaceUser` and
/// `ChatProjectUser`, which each extend `MinimalUser`), flattened.
public struct ACLUser<Role: WireEnum>: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var role: Role

    public init(
        id: String,
        username: String,
        name: String? = nil,
        avatarURL: String? = nil,
        role: Role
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

/// A group in an access list with its role (`ChatGroup`, `WorkspaceGroup` and
/// `ChatProjectGroup`, which each extend `Group`). Swift structs cannot
/// inherit, so the fields of `Group` are repeated.
public struct ACLGroup<Role: WireEnum>: Codable, Hashable, Sendable, Identifiable {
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
    public var role: Role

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
        role: Role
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

/// What a group row shows, whether the group comes from the organization or
/// from an access list.
public protocol SharedGroup {
    var id: String { get }
    var name: String { get }
    var displayName: String { get }
    var organizationID: String { get }
    var totalMemberCount: Int { get }
    var avatarURL: String { get }
}

extension Group: SharedGroup {}
extension ACLGroup: SharedGroup {}

extension SharedGroup {
    public var title: String { displayName.isEmpty ? name : displayName }
    /// The Everyone group's ID is the organization's.
    public var isEveryone: Bool { id == organizationID }
}
