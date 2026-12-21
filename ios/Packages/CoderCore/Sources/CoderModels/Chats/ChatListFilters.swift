import Foundation

/// `ChatListSource` (reference/types/agents.ts:949), the `source:` term of
/// the chat list query. The client only ever sends these two values.
public enum ChatListSource: String, Codable, Hashable, Sendable, CaseIterable {
    case createdByMe = "created_by_me"
    case sharedWithMe = "shared_with_me"
}

/// `ChatListPRStatusFilter` (`queries/chats.ts:54-59`), the `pr_status:` term.
/// `allCases` is `CHAT_LIST_PR_STATUS_ORDER`.
public enum ChatListPRStatusFilter: String, Codable, Hashable, Sendable, CaseIterable {
    case draft
    case open
    case merged
    case closed
    case none
}

/// The read filter of a chat list (`ChatListStatusFilter`, `queries/chats.ts:60`),
/// or `all` when no read filter applies.
public enum ChatListReadFilter: String, Codable, Hashable, Sendable {
    case all
    case read
    case unread
}

extension ChatStatus {
    /// `CHAT_STATUS_FILTER_ORDER` (`queries/chats.ts:61-67`). `interrupting`
    /// is folded into `running` when filtering.
    public static let filterOrder: [ChatStatus] = [.requiresAction, .error, .running, .waiting, .paused]

    /// `CHAT_STATUS_GROUP_ORDER` (`queries/chats.ts:70-77`), the order of the
    /// status sections when the list is grouped by status.
    public static let groupOrder: [ChatStatus] = [.requiresAction, .error, .running, .interrupting, .waiting, .paused]
}
