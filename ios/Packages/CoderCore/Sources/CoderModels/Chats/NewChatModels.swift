import Foundation

/// `ChatPersonalModelOverrideContext` (`agents.ts:1506`): the context a
/// personal model override applies to.
public enum ChatPersonalModelOverrideContext: WireEnum {
    case explore
    case general
    case root
    case unknown(String)

    public static let knownCases: [ChatPersonalModelOverrideContext] = [.explore, .general, .root]

    public var rawValue: String {
        switch self {
        case .explore: "explore"
        case .general: "general"
        case .root: "root"
        case .unknown(let value): value
        }
    }
}

/// `ChatPersonalModelOverrideMode` (`agents.ts:1522`): how a personal model
/// override picks its model.
public enum ChatPersonalModelOverrideMode: WireEnum {
    case chatDefault
    case deploymentDefault
    case model
    case unknown(String)

    public static let knownCases: [ChatPersonalModelOverrideMode] = [.chatDefault, .deploymentDefault, .model]

    public var rawValue: String {
        switch self {
        case .chatDefault: "chat_default"
        case .deploymentDefault: "deployment_default"
        case .model: "model"
        case .unknown(let value): value
        }
    }
}

/// `ChatModelOverrideContext` (`agents.ts:1322`): the context an organization
/// model override applies to.
public enum ChatModelOverrideContext: WireEnum {
    case advisor
    case compaction
    case computerUse
    case explore
    case general
    case titleGeneration
    case unknown(String)

    public static let knownCases: [ChatModelOverrideContext] = [
        .advisor, .compaction, .computerUse, .explore, .general, .titleGeneration,
    ]

    public var rawValue: String {
        switch self {
        case .advisor: "advisor"
        case .compaction: "compaction"
        case .computerUse: "computer_use"
        case .explore: "explore"
        case .general: "general"
        case .titleGeneration: "title_generation"
        case .unknown(let value): value
        }
    }
}

/// `CreateChatRequest` (`agents.ts:2354`): the request to create a new chat.
/// Nil fields are omitted on the wire.
public struct CreateChatRequest: Encodable, Hashable, Sendable {
    public var organizationID: String
    public var content: [ChatInputPart]
    public var title: String?
    public var workspaceID: String?
    public var projectID: String?
    public var modelConfigID: String?
    public var reasoningEffort: String?
    public var mcpServerIDs: [String]?
    public var planMode: ChatPlanMode?
    public var clientType: ChatClientType?

    public init(
        organizationID: String,
        content: [ChatInputPart],
        title: String? = nil,
        workspaceID: String? = nil,
        projectID: String? = nil,
        modelConfigID: String? = nil,
        reasoningEffort: String? = nil,
        mcpServerIDs: [String]? = nil,
        planMode: ChatPlanMode? = nil,
        clientType: ChatClientType? = nil
    ) {
        self.organizationID = organizationID
        self.content = content
        self.title = title
        self.workspaceID = workspaceID
        self.projectID = projectID
        self.modelConfigID = modelConfigID
        self.reasoningEffort = reasoningEffort
        self.mcpServerIDs = mcpServerIDs
        self.planMode = planMode
        self.clientType = clientType
    }

    enum CodingKeys: String, CodingKey {
        case organizationID = "organization_id"
        case content
        case title
        case workspaceID = "workspace_id"
        case projectID = "project_id"
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
        case mcpServerIDs = "mcp_server_ids"
        case planMode = "plan_mode"
        case clientType = "client_type"
    }
}

/// `MCPServerConfig` (`agents.ts:2788`): one organization MCP server
/// configuration. Admin-only OAuth2 and API key fields are ignored.
public struct MCPServerConfig: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var organizationID: String
    public var displayName: String
    public var slug: String
    public var description: String
    public var iconURL: String
    public var transport: String
    public var url: String
    public var authType: String
    public var availability: String
    public var enabled: Bool
    public var modelIntent: Bool
    public var allowInPlanMode: Bool
    public var authConnected: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case displayName = "display_name"
        case slug
        case description
        case iconURL = "icon_url"
        case transport
        case url
        case authType = "auth_type"
        case availability
        case enabled
        case modelIntent = "model_intent"
        case allowInPlanMode = "allow_in_plan_mode"
        case authConnected = "auth_connected"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// `ChatPersonalModelOverride` (`agents.ts:1497`): one personal model override
/// setting for a user.
public struct ChatPersonalModelOverride: Codable, Hashable, Sendable {
    public var context: ChatPersonalModelOverrideContext
    public var mode: ChatPersonalModelOverrideMode
    public var modelConfigID: String
    public var reasoningEffort: String?
    public var isSet: Bool

    public init(
        context: ChatPersonalModelOverrideContext,
        mode: ChatPersonalModelOverrideMode,
        modelConfigID: String,
        reasoningEffort: String?,
        isSet: Bool
    ) {
        self.context = context
        self.mode = mode
        self.modelConfigID = modelConfigID
        self.reasoningEffort = reasoningEffort
        self.isSet = isSet
    }

    enum CodingKeys: String, CodingKey {
        case context
        case mode
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
        case isSet = "is_set"
    }
}

/// `ChatModelOverrideResponse` (`agents.ts:1343`): the response body for one
/// chat model override.
public struct ChatModelOverrideResponse: Codable, Hashable, Sendable {
    public var context: ChatModelOverrideContext
    public var modelConfigID: String
    public var reasoningEffort: String?

    enum CodingKeys: String, CodingKey {
        case context
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
    }
}

/// `ChatPersonalModelOverrideDeploymentDefaults` (`agents.ts:1516`): the
/// deployment-level defaults used when a personal override selects
/// `deployment_default`.
public struct ChatPersonalModelOverrideDeploymentDefaults: Codable, Hashable, Sendable {
    public var general: ChatModelOverrideResponse
    public var explore: ChatModelOverrideResponse
}

/// `UserChatPersonalModelOverridesResponse` (`agents.ts:3649`): the response
/// body for user personal model override settings.
public struct UserChatPersonalModelOverridesResponse: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var root: ChatPersonalModelOverride
    public var general: ChatPersonalModelOverride
    public var explore: ChatPersonalModelOverride
    public var deploymentDefaults: ChatPersonalModelOverrideDeploymentDefaults

    enum CodingKeys: String, CodingKey {
        case enabled
        case root
        case general
        case explore
        case deploymentDefaults = "deployment_defaults"
    }
}