import Foundation

/// `GroupSource` (`Group.source`): how the group got its members.
public enum GroupSource: WireEnum {
    case oidc
    case user
    case unknown(String)

    public static let knownCases: [GroupSource] = [.oidc, .user]

    public var rawValue: String {
        switch self {
        case .oidc: "oidc"
        case .user: "user"
        case .unknown(let value): value
        }
    }
}

/// `ReducedUser` (`ReducedUser extends MinimalUser`), flattened.
public struct ReducedUser: Codable, Hashable, Sendable {
    public var id: String
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var email: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var lastSeenAt: Timestamp?
    public var status: UserStatus
    public var loginType: LoginType
    public var isServiceAccount: Bool?
    /// Deprecated on the web; kept because the API still sends it.
    public var themePreference: String?

    enum CodingKeys: String, CodingKey {
        case id, username, name
        case avatarURL = "avatar_url"
        case email
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastSeenAt = "last_seen_at"
        case status
        case loginType = "login_type"
        case isServiceAccount = "is_service_account"
        case themePreference = "theme_preference"
    }
}

/// `Group` from codersdk/groups.go. `members` may hold fewer entries than
/// `totalMemberCount` when the caller cannot read member details.
public struct Group: Codable, Hashable, Sendable, Identifiable {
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
        organizationDisplayName: String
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
    }
}

/// `OrganizationMemberWithUserData`
/// (`OrganizationMemberWithUserData extends OrganizationMember`), flattened.
public struct OrganizationMemberWithUserData: Codable, Hashable, Sendable, Identifiable {
    public var userID: String
    public var organizationID: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var roles: [SlimRole]
    public var username: String
    public var name: String?
    public var avatarURL: String?
    public var email: String
    public var status: UserStatus
    public var loginType: LoginType
    public var lastSeenAt: Timestamp?
    public var userCreatedAt: Timestamp
    public var userUpdatedAt: Timestamp
    public var isServiceAccount: Bool?
    public var globalRoles: [SlimRole]
    public var hasAISeat: Bool

    public var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case organizationID = "organization_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case roles
        case username, name
        case avatarURL = "avatar_url"
        case email
        case status
        case loginType = "login_type"
        case lastSeenAt = "last_seen_at"
        case userCreatedAt = "user_created_at"
        case userUpdatedAt = "user_updated_at"
        case isServiceAccount = "is_service_account"
        case globalRoles = "global_roles"
        case hasAISeat = "has_ai_seat"
    }
}

/// `PaginatedMembersResponse`.
public struct PaginatedMembersResponse: Codable, Hashable, Sendable {
    public var members: [OrganizationMemberWithUserData]
    public var count: Int
}