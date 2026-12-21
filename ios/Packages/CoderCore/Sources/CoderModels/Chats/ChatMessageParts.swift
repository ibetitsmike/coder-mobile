import Foundation

// Message part payloads beyond text and reasoning, mirroring the part
// interfaces in reference/types/agents.ts (codersdk/chats.go).

/// `ChatSkillSource`: where an invoked skill is stored.
public enum ChatSkillSource: WireEnum {
    case org
    case personal
    case project
    case workspace
    case unknown(String)

    public static let knownCases: [ChatSkillSource] = [.org, .personal, .project, .workspace]

    public var rawValue: String {
        switch self {
        case .org: "org"
        case .personal: "personal"
        case .project: "project"
        case .workspace: "workspace"
        case .unknown(let value): value
        }
    }
}

/// `ChatToolCallPart` (`type: "tool-call"`). `args` is `json.RawMessage` in Go
/// (`codersdk/chats.go:612`), so it decodes as any JSON value even though the TS
/// type says `Record<string, string>`.
public struct ChatToolCallPart: Codable, Hashable, Sendable {
    public var type: String = "tool-call"
    public var toolCallID: String?
    public var toolName: String?
    public var mcpServerConfigID: String?
    public var args: JSONValue?
    public var argsDelta: String?
    public var parsedCommands: [[String]]?
    public var providerExecuted: Bool?
    public var hookRewritten: Bool?
    public var createdAt: Timestamp?

    public init(
        toolCallID: String? = nil,
        toolName: String? = nil,
        mcpServerConfigID: String? = nil,
        args: JSONValue? = nil,
        argsDelta: String? = nil,
        parsedCommands: [[String]]? = nil,
        providerExecuted: Bool? = nil,
        hookRewritten: Bool? = nil,
        createdAt: Timestamp? = nil
    ) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.mcpServerConfigID = mcpServerConfigID
        self.args = args
        self.argsDelta = argsDelta
        self.parsedCommands = parsedCommands
        self.providerExecuted = providerExecuted
        self.hookRewritten = hookRewritten
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case type
        case toolCallID = "tool_call_id"
        case toolName = "tool_name"
        case mcpServerConfigID = "mcp_server_config_id"
        case args
        case argsDelta = "args_delta"
        case parsedCommands = "parsed_commands"
        case providerExecuted = "provider_executed"
        case hookRewritten = "hook_rewritten"
        case createdAt = "created_at"
    }
}

/// `ChatToolResultPart` (`type: "tool-result"`). `result` is the tool output,
/// which can be any JSON value.
public struct ChatToolResultPart: Codable, Hashable, Sendable {
    public var type: String = "tool-result"
    public var toolCallID: String?
    public var toolName: String?
    public var mcpServerConfigID: String?
    public var result: JSONValue?
    public var resultDelta: String?
    public var reasoningDelta: String?
    public var resultReset: Bool?
    public var isError: Bool?
    public var isMedia: Bool?
    public var providerExecuted: Bool?
    public var createdAt: Timestamp?

    public init(
        toolCallID: String? = nil,
        toolName: String? = nil,
        mcpServerConfigID: String? = nil,
        result: JSONValue? = nil,
        resultDelta: String? = nil,
        reasoningDelta: String? = nil,
        resultReset: Bool? = nil,
        isError: Bool? = nil,
        isMedia: Bool? = nil,
        providerExecuted: Bool? = nil,
        createdAt: Timestamp? = nil
    ) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.mcpServerConfigID = mcpServerConfigID
        self.result = result
        self.resultDelta = resultDelta
        self.reasoningDelta = reasoningDelta
        self.resultReset = resultReset
        self.isError = isError
        self.isMedia = isMedia
        self.providerExecuted = providerExecuted
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case type
        case toolCallID = "tool_call_id"
        case toolName = "tool_name"
        case mcpServerConfigID = "mcp_server_config_id"
        case result
        case resultDelta = "result_delta"
        case reasoningDelta = "reasoning_delta"
        case resultReset = "result_reset"
        case isError = "is_error"
        case isMedia = "is_media"
        case providerExecuted = "provider_executed"
        case createdAt = "created_at"
    }
}

/// `ChatSourcePart` (`type: "source"`): a web citation the agent used.
public struct ChatSourcePart: Codable, Hashable, Sendable {
    public var type: String = "source"
    public var url: String
    public var toolCallID: String?
    public var sourceID: String?
    public var title: String?

    public init(url: String, toolCallID: String? = nil, sourceID: String? = nil, title: String? = nil) {
        self.url = url
        self.toolCallID = toolCallID
        self.sourceID = sourceID
        self.title = title
    }

    enum CodingKeys: String, CodingKey {
        case type, url
        case toolCallID = "tool_call_id"
        case sourceID = "source_id"
        case title
    }
}

/// `ChatFilePart` (`type: "file"`). `data` holds an inline file's bytes, which
/// JSON carries as a base64 string.
public struct ChatFilePart: Codable, Hashable, Sendable {
    public var type: String = "file"
    public var mediaType: String
    public var name: String?
    public var data: String?
    public var fileID: String?

    public init(mediaType: String, name: String? = nil, data: String? = nil, fileID: String? = nil) {
        self.mediaType = mediaType
        self.name = name
        self.data = data
        self.fileID = fileID
    }

    enum CodingKeys: String, CodingKey {
        case type
        case mediaType = "media_type"
        case name, data
        case fileID = "file_id"
    }
}

/// `ChatFileReferencePart` (`type: "file-reference"`): a code excerpt a
/// comment referenced.
public struct ChatFileReferencePart: Codable, Hashable, Sendable {
    public var type: String = "file-reference"
    public var fileName: String
    public var startLine: Int
    public var endLine: Int
    public var content: String

    public init(fileName: String, startLine: Int, endLine: Int, content: String) {
        self.fileName = fileName
        self.startLine = startLine
        self.endLine = endLine
        self.content = content
    }

    enum CodingKeys: String, CodingKey {
        case type
        case fileName = "file_name"
        case startLine = "start_line"
        case endLine = "end_line"
        case content
    }
}

/// `ChatContextFilePart` (`type: "context-file"`): a file loaded into the LLM
/// context, such as an AGENTS.md instruction file.
public struct ChatContextFilePart: Codable, Hashable, Sendable {
    public var type: String = "context-file"
    public var contextFilePath: String
    public var contextFileTruncated: Bool?
    public var contextFileAgentID: String?

    public init(contextFilePath: String, contextFileTruncated: Bool? = nil, contextFileAgentID: String? = nil) {
        self.contextFilePath = contextFilePath
        self.contextFileTruncated = contextFileTruncated
        self.contextFileAgentID = contextFileAgentID
    }

    enum CodingKeys: String, CodingKey {
        case type
        case contextFilePath = "context_file_path"
        case contextFileTruncated = "context_file_truncated"
        case contextFileAgentID = "context_file_agent_id"
    }
}

/// `ChatSkillPart` (`type: "skill"`): a skill made available to the agent.
public struct ChatSkillPart: Codable, Hashable, Sendable {
    public var type: String = "skill"
    public var skillName: String
    public var skillDescription: String?

    public init(skillName: String, skillDescription: String? = nil) {
        self.skillName = skillName
        self.skillDescription = skillDescription
    }

    enum CodingKeys: String, CodingKey {
        case type
        case skillName = "skill_name"
        case skillDescription = "skill_description"
    }
}

/// `ChatWorkspaceFileReferencePart` (`type: "workspace-file-reference"`): a
/// workspace upload whose bytes live on the workspace filesystem.
public struct ChatWorkspaceFileReferencePart: Codable, Hashable, Sendable {
    public var type: String = "workspace-file-reference"
    public var workspaceFilePath: String
    public var workspaceFileName: String
    public var workspaceFileSize: Int
    public var workspaceFileWorkspaceID: String
    public var workspaceFileMediaType: String?

    public init(
        workspaceFilePath: String,
        workspaceFileName: String,
        workspaceFileSize: Int,
        workspaceFileWorkspaceID: String,
        workspaceFileMediaType: String? = nil
    ) {
        self.workspaceFilePath = workspaceFilePath
        self.workspaceFileName = workspaceFileName
        self.workspaceFileSize = workspaceFileSize
        self.workspaceFileWorkspaceID = workspaceFileWorkspaceID
        self.workspaceFileMediaType = workspaceFileMediaType
    }

    enum CodingKeys: String, CodingKey {
        case type
        case workspaceFilePath = "workspace_file_path"
        case workspaceFileName = "workspace_file_name"
        case workspaceFileSize = "workspace_file_size"
        case workspaceFileWorkspaceID = "workspace_file_workspace_id"
        case workspaceFileMediaType = "workspace_file_media_type"
    }
}

/// `ChatSkillInvocationPart` (`type: "skill-invocation"`): a skill the agent
/// invoked.
public struct ChatSkillInvocationPart: Codable, Hashable, Sendable {
    public var type: String = "skill-invocation"
    public var skillName: String
    public var skillSource: ChatSkillSource

    public init(skillName: String, skillSource: ChatSkillSource) {
        self.skillName = skillName
        self.skillSource = skillSource
    }

    enum CodingKeys: String, CodingKey {
        case type
        case skillName = "skill_name"
        case skillSource = "skill_source"
    }
}

/// `ChatHookNoticePart` (`type: "hook-notice"`): a notice emitted by a
/// lifecycle hook.
public struct ChatHookNoticePart: Codable, Hashable, Sendable {
    public var type: String = "hook-notice"
    public var text: String

    public init(text: String) {
        self.text = text
    }
}