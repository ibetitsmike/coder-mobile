import Foundation

/// `Chat` from codersdk/chats.go (reference/types/agents.ts).
///
/// Optional properties are fields marked `?` or `| null` in the TypeScript
/// declaration. Required fields stay non-optional so a payload that breaks the
/// contract fails loudly in fixture tests.
public struct Chat: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var organizationID: String
    public var ownerID: String
    public var ownerUsername: String?
    public var ownerName: String?
    public var workspaceID: String?
    public var projectID: String?
    public var buildID: String?
    public var agentID: String?
    public var parentChatID: String?
    public var automationID: String?
    public var rootChatID: String?
    public var lastModelConfigID: String
    public var lastReasoningEffort: String?
    public var title: String
    public var titleSource: ChatTitleSource
    public var titleUpdatedAt: Timestamp
    public var status: ChatStatus
    public var planMode: ChatPlanMode?
    public var lastError: ChatError?
    public var lastTurnSummary: String?
    public var summary: String?
    public var diffStatus: ChatDiffStatus?
    public var diffStatuses: [ChatDiffStatus]?
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var archived: Bool
    public var shared: Bool
    public var pinOrder: Int32
    @NullAsEmpty public var mcpServerIDs: [String]
    @NullAsEmpty public var labels: [String: String]
    public var files: [ChatFileMetadata]?
    public var hasUnread: Bool
    public var context: ChatContext?
    /// The chat waits for an answer to its question or to its request to use a workspace. Not in coder/coder.
    public var forkActivity: ForkChatActivity?
    public var queuedForCapacity: Bool?
    public var warnings: [String]?
    public var clientType: ChatClientType
    public var inlineMCPServers: [InlineMCPServer]?
    @NullAsEmpty public var children: [Chat]

    public struct ForkChatActivity: Codable, Hashable, Sendable {
        public var waitsForAnswer: Bool?

        enum CodingKeys: String, CodingKey {
            case waitsForAnswer = "waits_for_answer"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case ownerID = "owner_id"
        case ownerUsername = "owner_username"
        case ownerName = "owner_name"
        case workspaceID = "workspace_id"
        case projectID = "project_id"
        case buildID = "build_id"
        case agentID = "agent_id"
        case parentChatID = "parent_chat_id"
        case automationID = "automation_id"
        case rootChatID = "root_chat_id"
        case lastModelConfigID = "last_model_config_id"
        case lastReasoningEffort = "last_reasoning_effort"
        case title
        case titleSource = "title_source"
        case titleUpdatedAt = "title_updated_at"
        case status
        case planMode = "plan_mode"
        case lastError = "last_error"
        case lastTurnSummary = "last_turn_summary"
        case summary
        case diffStatus = "diff_status"
        case diffStatuses = "diff_statuses"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case archived
        case shared
        case pinOrder = "pin_order"
        case mcpServerIDs = "mcp_server_ids"
        case labels
        case files
        case hasUnread = "has_unread"
        case context
        case forkActivity = "fork_activity"
        case queuedForCapacity = "queued_for_capacity"
        case warnings
        case clientType = "client_type"
        case inlineMCPServers = "inline_mcp_servers"
        case children
    }
}

extension Chat {
    /// The status for the user: an idle chat that waits for an answer needs them.
    /// The server's status stays `status`.
    public var shownStatus: ChatStatus {
        status == .waiting && !archived && forkActivity?.waitsForAnswer == true ? .requiresAction : status
    }

    /// The agent goes on working while its question is open.
    public var asksWhileWorking: Bool { (status == .running || status == .interrupting) && !archived && forkActivity?.waitsForAnswer == true }
}

/// `ChatError`: a terminal chat error in persisted chat state or the live stream.
public struct ChatError: Codable, Hashable, Sendable {
    public var message: String
    public var detail: String?
    public var kind: ChatErrorKind?
    public var provider: String?
    public var retryable: Bool
    public var statusCode: Int?

    enum CodingKeys: String, CodingKey {
        case message, detail, kind, provider, retryable
        case statusCode = "status_code"
    }
}

/// `ChatDiffStatus`: the git and pull request state of one ref a chat tracks.
public struct ChatDiffStatus: Codable, Hashable, Sendable {
    public var chatID: String
    public var remoteOrigin: String?
    public var gitBranch: String?
    public var url: String?
    /// A free-form string on the wire (`string`, not a union).
    public var pullRequestState: String?
    public var pullRequestTitle: String
    public var pullRequestDraft: Bool
    public var changesRequested: Bool
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    public var authorLogin: String?
    public var authorAvatarURL: String?
    public var baseBranch: String?
    public var headBranch: String?
    public var prNumber: Int?
    public var commits: Int?
    public var approved: Bool?
    public var reviewerCount: Int?
    public var refreshedAt: Timestamp?
    public var staleAt: Timestamp?

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case remoteOrigin = "remote_origin"
        case gitBranch = "git_branch"
        case url
        case pullRequestState = "pull_request_state"
        case pullRequestTitle = "pull_request_title"
        case pullRequestDraft = "pull_request_draft"
        case changesRequested = "changes_requested"
        case additions, deletions
        case changedFiles = "changed_files"
        case authorLogin = "author_login"
        case authorAvatarURL = "author_avatar_url"
        case baseBranch = "base_branch"
        case headBranch = "head_branch"
        case prNumber = "pr_number"
        case commits, approved
        case reviewerCount = "reviewer_count"
        case refreshedAt = "refreshed_at"
        case staleAt = "stale_at"
    }
}

/// `ChatFileMetadata`: metadata about a file associated with a chat.
public struct ChatFileMetadata: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var ownerID: String
    public var organizationID: String
    public var name: String
    public var mimeType: String
    public var sizeBytes: Int64
    public var createdAt: Timestamp

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case organizationID = "organization_id"
        case name
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case createdAt = "created_at"
    }
}

/// `ChatContext`: the chat's pinned workspace-context state.
public struct ChatContext: Codable, Hashable, Sendable {
    public var dirty: Bool
    public var dirtySince: Timestamp?
    public var error: String?
    public var resources: [ChatContextResource]?

    enum CodingKeys: String, CodingKey {
        case dirty
        case dirtySince = "dirty_since"
        case error, resources
    }
}

/// `ChatContextResource`: one resource in the pinned workspace-context inventory.
public struct ChatContextResource: Codable, Hashable, Sendable {
    public var source: String
    public var kind: ChatContextResourceKind
    public var sourcePath: String?
    public var sizeBytes: Int64
    public var skillName: String?
    public var skillDescription: String?
    public var tools: [ChatContextTool]?
    public var status: ChatContextResourceStatus
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case source, kind
        case sourcePath = "source_path"
        case sizeBytes = "size_bytes"
        case skillName = "skill_name"
        case skillDescription = "skill_description"
        case tools, status, error
    }
}

/// `ChatContextTool`: one tool exposed by a pinned MCP server.
public struct ChatContextTool: Codable, Hashable, Sendable {
    public var name: String
    public var description: String?
}

/// `InlineMCPServer`: an MCP server declared by value on one chat.
public struct InlineMCPServer: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var slug: String
    public var url: String
    public var hasCustomHeaders: Bool
    public var toolAllowList: [String]
    public var toolDenyList: [String]
    public var allowInSubagents: Bool
    public var forwardCoderHeaders: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp

    enum CodingKeys: String, CodingKey {
        case id, slug, url
        case hasCustomHeaders = "has_custom_headers"
        case toolAllowList = "tool_allow_list"
        case toolDenyList = "tool_deny_list"
        case allowInSubagents = "allow_in_subagents"
        case forwardCoderHeaders = "forward_coder_headers"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}
