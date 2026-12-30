import Foundation

// Mirrors codersdk/chats.go watch-stream types (reference/types/agents.ts
// lines 85-88, 2040-2044, 2172-2195, 2550-2553).

/// `ChatWatchEventKind`. An unknown value keeps the wire string so the stream
/// never drops an event kind this build does not know.
public enum ChatWatchEventKind: WireEnum {
    case actionRequired
    case chatSummaryChange
    case contextDirty
    case created
    case deleted
    case diffStatusChange
    case forkChange
    case projectChange
    case statusChange
    case summaryChange
    case titleChange
    case unknown(String)

    public static let knownCases: [ChatWatchEventKind] = [
        .actionRequired, .chatSummaryChange, .contextDirty, .created, .deleted,
        .diffStatusChange, .forkChange, .projectChange, .statusChange, .summaryChange, .titleChange,
    ]

    public var rawValue: String {
        switch self {
        case .actionRequired: "action_required"
        case .chatSummaryChange: "chat_summary_change"
        case .contextDirty: "context_dirty"
        case .created: "created"
        case .deleted: "deleted"
        case .diffStatusChange: "diff_status_change"
        case .forkChange: "fork_change"
        case .projectChange: "project_change"
        case .statusChange: "status_change"
        case .summaryChange: "summary_change"
        case .titleChange: "title_change"
        case .unknown(let value): value
        }
    }
}

/// `ChatWatchEvent`: one event from the global chat watch stream.
public struct ChatWatchEvent: Codable, Hashable, Sendable {
    public var kind: ChatWatchEventKind
    public var chat: Chat
    public var toolCalls: [ChatStreamToolCall]?
    public var changedDiffStatus: ChangedDiffStatus?
    public var forkChange: ForkChange?

    enum CodingKeys: String, CodingKey {
        case kind, chat
        case toolCalls = "tool_calls"
        case changedDiffStatus = "changed_diff_status"
        case forkChange = "fork_change"
    }

    /// The new activity of some chats. Such an event has no chat. Not in coder/coder.
    public struct ForkChange: Codable, Hashable, Sendable {
        public var activity: [Update]?

        public struct Update: Codable, Hashable, Sendable {
            public var chatID: String
            public var activity: Chat.ForkChatActivity
            enum CodingKeys: String, CodingKey { case chatID = "chat_id", activity }
        }
    }
}

/// `ChatStreamToolCall`: a pending dynamic tool call the client must execute.
public struct ChatStreamToolCall: Codable, Hashable, Sendable {
    public var toolCallID: String
    public var toolName: String
    public var args: String

    enum CodingKeys: String, CodingKey {
        case toolCallID = "tool_call_id"
        case toolName = "tool_name"
        case args
    }
}

/// `ChangedDiffStatus`: the diff status of one ref after a change.
public struct ChangedDiffStatus: Codable, Hashable, Sendable {
    public var ref: DiffStatusRef
    public var status: ChatDiffStatus?
}

/// `DiffStatusRef`: one ref a chat tracks. A chat has one diff status per ref.
public struct DiffStatusRef: Codable, Hashable, Sendable {
    public var remoteOrigin: String
    public var gitBranch: String

    public init(remoteOrigin: String, gitBranch: String) {
        self.remoteOrigin = remoteOrigin
        self.gitBranch = gitBranch
    }

    enum CodingKeys: String, CodingKey {
        case remoteOrigin = "remote_origin"
        case gitBranch = "git_branch"
    }
}