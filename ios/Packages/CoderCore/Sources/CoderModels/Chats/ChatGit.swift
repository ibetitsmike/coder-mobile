import Foundation

/// `WorkspaceAgentGitClientMessageType`. The client asks the agent to rescan
/// its repositories; there is only one value today.
public enum WorkspaceAgentGitClientMessageType: WireEnum {
    case refresh
    case unknown(String)

    public static let knownCases: [WorkspaceAgentGitClientMessageType] = [.refresh]

    public var rawValue: String {
        switch self {
        case .refresh: "refresh"
        case .unknown(let value): value
        }
    }
}

/// `WorkspaceAgentGitServerMessageType`.
public enum WorkspaceAgentGitServerMessageType: WireEnum {
    case changes
    case error
    case unknown(String)

    public static let knownCases: [WorkspaceAgentGitServerMessageType] = [.changes, .error]

    public var rawValue: String {
        switch self {
        case .changes: "changes"
        case .error: "error"
        case .unknown(let value): value
        }
    }
}

/// `WorkspaceAgentGitClientMessage`: what the app sends on the git stream.
public struct WorkspaceAgentGitClientMessage: Codable, Hashable, Sendable {
    public var type: WorkspaceAgentGitClientMessageType

    public init(type: WorkspaceAgentGitClientMessageType) {
        self.type = type
    }

    enum CodingKeys: String, CodingKey {
        case type
    }
}

/// `WorkspaceAgentGitServerMessage`: a repository scan result or a scan error.
public struct WorkspaceAgentGitServerMessage: Codable, Hashable, Sendable {
    public var type: WorkspaceAgentGitServerMessageType
    public var scannedAt: Timestamp?
    public var repositories: [WorkspaceAgentRepoChanges]?
    public var message: String?

    public init(
        type: WorkspaceAgentGitServerMessageType,
        scannedAt: Timestamp? = nil,
        repositories: [WorkspaceAgentRepoChanges]? = nil,
        message: String? = nil
    ) {
        self.type = type
        self.scannedAt = scannedAt
        self.repositories = repositories
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case type
        case scannedAt = "scanned_at"
        case repositories
        case message
    }
}

/// `WorkspaceAgentRepoChanges`: one repository the agent scanned.
public struct WorkspaceAgentRepoChanges: Codable, Hashable, Sendable {
    public var repoRoot: String
    public var branch: String
    public var remoteOrigin: String?
    public var unifiedDiff: String?
    public var removed: Bool?

    public init(
        repoRoot: String,
        branch: String,
        remoteOrigin: String? = nil,
        unifiedDiff: String? = nil,
        removed: Bool? = nil
    ) {
        self.repoRoot = repoRoot
        self.branch = branch
        self.remoteOrigin = remoteOrigin
        self.unifiedDiff = unifiedDiff
        self.removed = removed
    }

    enum CodingKeys: String, CodingKey {
        case repoRoot = "repo_root"
        case branch
        case remoteOrigin = "remote_origin"
        case unifiedDiff = "unified_diff"
        case removed
    }
}

public struct ChatDiffExternalAuth: Codable, Hashable, Sendable {
    public var providerID: String
    public var displayName: String
    public var displayIcon: String
    public var authenticateURL: String

    enum CodingKeys: String, CodingKey {
        case providerID = "provider_id"
        case displayName = "display_name"
        case displayIcon = "display_icon"
        case authenticateURL = "authenticate_url"
    }
}

/// `ChatDiffContents`: the diff a chat tracks, fetched for the right panel.
public struct ChatDiffContents: Codable, Hashable, Sendable {
    public var chatID: String
    public var provider: String?
    public var remoteOrigin: String?
    public var branch: String?
    public var pullRequestURL: String?
    public var diff: String?
    public var externalAuthRequired: ChatDiffExternalAuth?

    public init(
        chatID: String,
        provider: String? = nil,
        remoteOrigin: String? = nil,
        branch: String? = nil,
        pullRequestURL: String? = nil,
        diff: String? = nil,
        externalAuthRequired: ChatDiffExternalAuth? = nil
    ) {
        self.chatID = chatID
        self.provider = provider
        self.remoteOrigin = remoteOrigin
        self.branch = branch
        self.pullRequestURL = pullRequestURL
        self.diff = diff
        self.externalAuthRequired = externalAuthRequired
    }

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case provider
        case remoteOrigin = "remote_origin"
        case branch
        case pullRequestURL = "pull_request_url"
        case diff
        case externalAuthRequired = "external_auth_required"
    }
}

/// `ChatDiffFileContents`: a file of the chat's workspace as it is now.
public struct ChatDiffFileContents: Codable, Hashable, Sendable {
    public var contents: String

    public init(contents: String) {
        self.contents = contents
    }
}

extension Chat {
    /// The chat whose tree a cost covers: the first non-empty of
    /// `root_chat_id`, `parent_chat_id` and `id` (`getChatCostTreeID`,
    /// `chatHelpers.ts:106-111`, with the callers' `?? chat.id`).
    public var costTreeID: String {
        [rootChatID, parentChatID, id].compactMap { $0 }.first { !$0.isEmpty } ?? id
    }
}

/// `ChatCost`: what a chat has cost so far.
public struct ChatCost: Codable, Hashable, Sendable {
    public var chatID: String
    public var totalCostMicros: Int64
    public var requestCount: Int64
    public var unpricedRequestCount: Int64

    public init(
        chatID: String,
        totalCostMicros: Int64,
        requestCount: Int64,
        unpricedRequestCount: Int64
    ) {
        self.chatID = chatID
        self.totalCostMicros = totalCostMicros
        self.requestCount = requestCount
        self.unpricedRequestCount = unpricedRequestCount
    }

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case totalCostMicros = "total_cost_micros"
        case requestCount = "request_count"
        case unpricedRequestCount = "unpriced_request_count"
    }
}