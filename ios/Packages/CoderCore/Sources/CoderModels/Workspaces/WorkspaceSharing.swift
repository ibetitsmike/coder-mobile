import Foundation

public typealias WorkspaceUser = ACLUser<WorkspaceRole>
public typealias WorkspaceGroup = ACLGroup<WorkspaceRole>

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
