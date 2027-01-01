import Foundation

/// A `request_workspace` call that waits for the user (`ChatWorkspaceRequest` in ibetitsmike/coder).
public struct ChatWorkspaceRequest: Codable, Hashable, Sendable {
    public struct Workspace: Codable, Hashable, Sendable {
        public var owner: String
        public var name: String
        public var template: String
        public var status: String
        /// It belongs to someone else.
        public var shared: Bool?
    }

    public var toolCallID: String
    public var workspace: Workspace

    enum CodingKeys: String, CodingKey {
        case toolCallID = "tool_call_id", workspace
    }
}

public struct AnswerChatWorkspaceRequest: Codable, Hashable, Sendable {
    public var toolCallID: String
    public var approve: Bool

    public init(toolCallID: String, approve: Bool) {
        self.toolCallID = toolCallID
        self.approve = approve
    }

    enum CodingKeys: String, CodingKey {
        case toolCallID = "tool_call_id", approve
    }
}
