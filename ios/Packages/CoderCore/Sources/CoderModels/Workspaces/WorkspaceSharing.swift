import Foundation

/// `WorkspaceUser` (`WorkspaceUser extends MinimalUser`), flattened.
public struct WorkspaceUser: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var role: WorkspaceRole

    public init(id: String, username: String, name: String? = nil, avatarURL: String? = nil, role: WorkspaceRole) {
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

/// `WorkspaceGroup` (`WorkspaceGroup extends Group`): the group fields plus
/// the workspace role.
public struct WorkspaceGroup: Codable, Hashable, Sendable, Identifiable {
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
    public var role: WorkspaceRole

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
        role: WorkspaceRole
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

/// `WorkspaceACL`: who a workspace is shared with. The owner is never
/// listed; the groups key is the singular `group`.
public struct WorkspaceACL: Codable, Hashable, Sendable {
    public var users: [WorkspaceUser]
    public var groups: [WorkspaceGroup]

    public init(users: [WorkspaceUser], groups: [WorkspaceGroup]) {
        self.users = users
        self.groups = groups
    }

    enum CodingKeys: String, CodingKey {
        case users
        case groups = "group"
    }
}

/// `UpdateWorkspaceACL`: grants, replaces or (with `.none`) removes roles.
/// Nil dictionaries are omitted on the wire, so an absent key means no change.
public struct UpdateWorkspaceACL: Encodable, Hashable, Sendable {
    public var userRoles: [String: WorkspaceRole]?
    public var groupRoles: [String: WorkspaceRole]?

    public init(userRoles: [String: WorkspaceRole]? = nil, groupRoles: [String: WorkspaceRole]? = nil) {
        self.userRoles = userRoles
        self.groupRoles = groupRoles
    }

    enum CodingKeys: String, CodingKey {
        case userRoles = "user_roles"
        case groupRoles = "group_roles"
    }
}

/// `ShareableWorkspaceOwners`: whose workspaces an organization lets be shared.
public enum ShareableWorkspaceOwners: WireEnum {
    case everyone
    case none
    case serviceAccounts
    case unknown(String)

    public static let knownCases: [ShareableWorkspaceOwners] = [.everyone, .none, .serviceAccounts]

    public var rawValue: String {
        switch self {
        case .everyone: "everyone"
        case .none: "none"
        case .serviceAccounts: "service_accounts"
        case .unknown(let value): value
        }
    }
}

/// `WorkspaceSharingSettings` (`codersdk/workspacesharing.go`), an
/// organization's sharing setting. `sharingDisabled` also holds when the
/// deployment disables sharing.
public struct WorkspaceSharingSettings: Codable, Hashable, Sendable {
    public var sharingGloballyDisabled: Bool
    public var sharingDisabled: Bool
    public var shareableWorkspaceOwners: ShareableWorkspaceOwners

    public init(sharingGloballyDisabled: Bool = false, sharingDisabled: Bool, shareableWorkspaceOwners: ShareableWorkspaceOwners = .everyone) {
        self.sharingGloballyDisabled = sharingGloballyDisabled
        self.sharingDisabled = sharingDisabled
        self.shareableWorkspaceOwners = shareableWorkspaceOwners
    }

    enum CodingKeys: String, CodingKey {
        case sharingGloballyDisabled = "sharing_globally_disabled"
        case sharingDisabled = "sharing_disabled"
        case shareableWorkspaceOwners = "shareable_workspace_owners"
    }
}
