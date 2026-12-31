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

public typealias ChatUser = ACLUser<ChatRole>
public typealias ChatGroup = ACLGroup<ChatRole>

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