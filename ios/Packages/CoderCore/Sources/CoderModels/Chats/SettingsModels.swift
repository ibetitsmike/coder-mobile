import Foundation

// Mirrors codersdk types for the Agents user settings screens:
// user preferences, personal instructions, compaction thresholds,
// provider keys, skill preferences and the MCP OAuth2 disconnect response.
// Line references are `site/src/api/typesGenerated.ts` unless noted.

/// `AgentChatSendShortcut` (`agents.ts:8`): which key combination sends a chat
/// message.
public enum AgentChatSendShortcut: WireEnum {
    case enter
    case modifierEnter
    case unknown(String)

    public static let knownCases: [AgentChatSendShortcut] = [.enter, .modifierEnter]

    public var rawValue: String {
        switch self {
        case .enter: "enter"
        case .modifierEnter: "modifier_enter"
        case .unknown(let value): value
        }
    }
}

/// `AgentDisplayMode` (`agents.ts:16`): how shell output and code diffs are
/// displayed by default.
public enum AgentDisplayMode: WireEnum {
    case alwaysCollapsed
    case alwaysExpanded
    case auto
    case unknown(String)

    public static let knownCases: [AgentDisplayMode] = [.alwaysCollapsed, .alwaysExpanded, .auto]

    public var rawValue: String {
        switch self {
        case .alwaysCollapsed: "always_collapsed"
        case .alwaysExpanded: "always_expanded"
        case .auto: "auto"
        case .unknown(let value): value
        }
    }
}

/// `ThinkingDisplayMode` (`agents.ts:3233`): how thinking blocks are displayed
/// by default.
public enum ThinkingDisplayMode: WireEnum {
    case alwaysCollapsed
    case alwaysExpanded
    case auto
    case preview
    case unknown(String)

    public static let knownCases: [ThinkingDisplayMode] = [.alwaysCollapsed, .alwaysExpanded, .auto, .preview]

    public var rawValue: String {
        switch self {
        case .alwaysCollapsed: "always_collapsed"
        case .alwaysExpanded: "always_expanded"
        case .auto: "auto"
        case .preview: "preview"
        case .unknown(let value): value
        }
    }
}

/// `AIProviderType` (`typesGenerated.ts:721`): which provider a key or model
/// belongs to.
public enum AIProviderType: WireEnum {
    case anthropic
    case azure
    case bedrock
    case copilot
    case google
    case openai
    case openaiCompat
    case openrouter
    case vercel
    case unknown(String)

    public static let knownCases: [AIProviderType] = [
        .anthropic, .azure, .bedrock, .copilot, .google,
        .openai, .openaiCompat, .openrouter, .vercel,
    ]

    public var rawValue: String {
        switch self {
        case .anthropic: "anthropic"
        case .azure: "azure"
        case .bedrock: "bedrock"
        case .copilot: "copilot"
        case .google: "google"
        case .openai: "openai"
        case .openaiCompat: "openai-compat"
        case .openrouter: "openrouter"
        case .vercel: "vercel"
        case .unknown(let value): value
        }
    }
}

/// `UserPreferenceSettings` (`agents.ts:3674`): the user's chat display and
/// shortcut preferences.
public struct UserPreferenceSettings: Codable, Hashable, Sendable {
    public var thinkingDisplayMode: ThinkingDisplayMode
    public var shellToolDisplayMode: AgentDisplayMode
    public var codeDiffDisplayMode: AgentDisplayMode
    /// Nil from servers that dropped the setting and always collapse steps.
    public var collapseAssistantSteps: Bool?
    public var agentChatSendShortcut: AgentChatSendShortcut
    public var chatOverviewSectionOrder: [String]?
    public var favoriteModelIDs: [String]?

    public init(
        thinkingDisplayMode: ThinkingDisplayMode,
        shellToolDisplayMode: AgentDisplayMode,
        codeDiffDisplayMode: AgentDisplayMode,
        collapseAssistantSteps: Bool?,
        agentChatSendShortcut: AgentChatSendShortcut,
        chatOverviewSectionOrder: [String]? = nil,
        favoriteModelIDs: [String]? = nil
    ) {
        self.thinkingDisplayMode = thinkingDisplayMode
        self.shellToolDisplayMode = shellToolDisplayMode
        self.codeDiffDisplayMode = codeDiffDisplayMode
        self.collapseAssistantSteps = collapseAssistantSteps
        self.agentChatSendShortcut = agentChatSendShortcut
        self.chatOverviewSectionOrder = chatOverviewSectionOrder
        self.favoriteModelIDs = favoriteModelIDs
    }

    enum CodingKeys: String, CodingKey {
        case thinkingDisplayMode = "thinking_display_mode"
        case shellToolDisplayMode = "shell_tool_display_mode"
        case codeDiffDisplayMode = "code_diff_display_mode"
        case collapseAssistantSteps = "collapse_assistant_steps"
        case agentChatSendShortcut = "agent_chat_send_shortcut"
        case chatOverviewSectionOrder = "chat_overview_section_order"
        case favoriteModelIDs = "favorite_model_ids"
    }
}

/// `UpdateUserPreferenceSettingsRequest` (`typesGenerated.ts:12034`): only the
/// fields the user changed are sent; nil fields are omitted on the wire.
public struct UpdateUserPreferenceSettingsRequest: Codable, Hashable, Sendable {
    public var thinkingDisplayMode: ThinkingDisplayMode?
    public var shellToolDisplayMode: AgentDisplayMode?
    public var codeDiffDisplayMode: AgentDisplayMode?
    public var collapseAssistantSteps: Bool?
    public var agentChatSendShortcut: AgentChatSendShortcut?
    public var chatOverviewSectionOrder: [String]?
    public var favoriteModelIDs: [String]?

    public init(
        thinkingDisplayMode: ThinkingDisplayMode? = nil,
        shellToolDisplayMode: AgentDisplayMode? = nil,
        codeDiffDisplayMode: AgentDisplayMode? = nil,
        collapseAssistantSteps: Bool? = nil,
        agentChatSendShortcut: AgentChatSendShortcut? = nil,
        chatOverviewSectionOrder: [String]? = nil,
        favoriteModelIDs: [String]? = nil
    ) {
        self.thinkingDisplayMode = thinkingDisplayMode
        self.shellToolDisplayMode = shellToolDisplayMode
        self.codeDiffDisplayMode = codeDiffDisplayMode
        self.collapseAssistantSteps = collapseAssistantSteps
        self.agentChatSendShortcut = agentChatSendShortcut
        self.chatOverviewSectionOrder = chatOverviewSectionOrder
        self.favoriteModelIDs = favoriteModelIDs
    }

    enum CodingKeys: String, CodingKey {
        case thinkingDisplayMode = "thinking_display_mode"
        case shellToolDisplayMode = "shell_tool_display_mode"
        case codeDiffDisplayMode = "code_diff_display_mode"
        case collapseAssistantSteps = "collapse_assistant_steps"
        case agentChatSendShortcut = "agent_chat_send_shortcut"
        case chatOverviewSectionOrder = "chat_overview_section_order"
        case favoriteModelIDs = "favorite_model_ids"
    }
}

/// `UserChatCustomPrompt` (`agents.ts:3629`): the user's personal
/// instructions, sent and returned by the same endpoint.
public struct UserChatCustomPrompt: Codable, Hashable, Sendable {
    public var customPrompt: String

    public init(customPrompt: String) {
        self.customPrompt = customPrompt
    }

    enum CodingKeys: String, CodingKey {
        case customPrompt = "custom_prompt"
    }
}

/// `UserChatCompactionThreshold` (`agents.ts:3610`): one per-model compaction
/// threshold override.
public struct UserChatCompactionThreshold: Codable, Hashable, Sendable {
    public var modelConfigID: String
    public var thresholdPercent: Int

    public init(modelConfigID: String, thresholdPercent: Int) {
        self.modelConfigID = modelConfigID
        self.thresholdPercent = thresholdPercent
    }

    enum CodingKeys: String, CodingKey {
        case modelConfigID = "model_config_id"
        case thresholdPercent = "threshold_percent"
    }
}

/// `UserChatCompactionThresholds` (`agents.ts:3620`): the user's per-model
/// compaction threshold overrides.
public struct UserChatCompactionThresholds: Codable, Hashable, Sendable {
    public var thresholds: [UserChatCompactionThreshold]

    public init(thresholds: [UserChatCompactionThreshold]) {
        self.thresholds = thresholds
    }
}

/// `UpdateUserChatCompactionThresholdRequest` (`agents.ts:3544`): a percentage
/// from 0 to 100.
public struct UpdateUserChatCompactionThresholdRequest: Codable, Hashable, Sendable {
    public var thresholdPercent: Int

    public init(thresholdPercent: Int) {
        self.thresholdPercent = thresholdPercent
    }

    enum CodingKeys: String, CodingKey {
        case thresholdPercent = "threshold_percent"
    }
}

/// `ChatModelOverridesResponse` (`agents.ts:1353`): the response body for
/// organization chat model overrides.
public struct ChatModelOverridesResponse: Codable, Hashable, Sendable {
    public var overrides: [ChatModelOverrideResponse]

    public init(overrides: [ChatModelOverrideResponse]) {
        self.overrides = overrides
    }
}

/// `UpdateUserChatPersonalModelOverrideRequest` (`agents.ts:3562`): the
/// request body for updating one personal model override. Nil fields are
/// omitted on the wire.
public struct UpdateUserChatPersonalModelOverrideRequest: Codable, Hashable, Sendable {
    public var mode: ChatPersonalModelOverrideMode
    public var modelConfigID: String
    public var reasoningEffort: String?

    public init(
        mode: ChatPersonalModelOverrideMode,
        modelConfigID: String,
        reasoningEffort: String? = nil
    ) {
        self.mode = mode
        self.modelConfigID = modelConfigID
        self.reasoningEffort = reasoningEffort
    }

    enum CodingKeys: String, CodingKey {
        case mode
        case modelConfigID = "model_config_id"
        case reasoningEffort = "reasoning_effort"
    }
}

/// `AIProviderSummary` (`typesGenerated.ts:710`): provider metadata embedded in
/// other API responses; key material is never included.
public struct AIProviderSummary: Codable, Hashable, Sendable {
    public var id: String
    public var type: AIProviderType
    public var name: String
    public var displayName: String
    public var icon: String
    public var enabled: Bool
    public var deleted: Bool

    public init(
        id: String,
        type: AIProviderType,
        name: String,
        displayName: String,
        icon: String,
        enabled: Bool,
        deleted: Bool
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.displayName = displayName
        self.icon = icon
        self.enabled = enabled
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case id, type, name
        case displayName = "display_name"
        case icon, enabled, deleted
    }
}

/// `UserAIProviderKeyConfig` (`typesGenerated.ts:12348`): a provider summary
/// from the current user's perspective. It reports key presence but never
/// returns key material.
public struct UserAIProviderKeyConfig: Codable, Hashable, Sendable {
    public var provider: AIProviderSummary
    public var hasUserAPIKey: Bool
    public var hasProviderAPIKey: Bool
    public var byokEnabled: Bool

    public init(
        provider: AIProviderSummary,
        hasUserAPIKey: Bool,
        hasProviderAPIKey: Bool,
        byokEnabled: Bool
    ) {
        self.provider = provider
        self.hasUserAPIKey = hasUserAPIKey
        self.hasProviderAPIKey = hasProviderAPIKey
        self.byokEnabled = byokEnabled
    }

    enum CodingKeys: String, CodingKey {
        case provider
        case hasUserAPIKey = "has_user_api_key"
        case hasProviderAPIKey = "has_provider_api_key"
        case byokEnabled = "byok_enabled"
    }
}

/// `CreateUserAIProviderKeyRequest` (`typesGenerated.ts:5070`): sets or
/// replaces the user's API key for a provider.
public struct CreateUserAIProviderKeyRequest: Codable, Hashable, Sendable {
    public var apiKey: String

    public init(apiKey: String) {
        self.apiKey = apiKey
    }

    enum CodingKeys: String, CodingKey {
        case apiKey = "api_key"
    }
}

/// `MCPServerOAuth2DisconnectResponse` (`agents.ts:2886`): reports whether the
/// removed token was revoked at the provider.
public struct MCPServerOAuth2DisconnectResponse: Codable, Hashable, Sendable {
    public var tokenRevoked: Bool
    public var tokenRevocationError: String?

    public init(tokenRevoked: Bool, tokenRevocationError: String? = nil) {
        self.tokenRevoked = tokenRevoked
        self.tokenRevocationError = tokenRevocationError
    }

    enum CodingKeys: String, CodingKey {
        case tokenRevoked = "token_revoked"
        case tokenRevocationError = "token_revocation_error"
    }
}

/// `OrganizationSkillPreferences` (`typesGenerated.ts:8628`): an organization
/// member's choices about the organization skills that load into their chats.
public struct OrganizationSkillPreferences: Codable, Hashable, Sendable {
    public var membersCanDisableSkills: Bool
    public var allSkillsDisabled: Bool
    public var disabledSkillIDs: [String]

    public init(
        membersCanDisableSkills: Bool,
        allSkillsDisabled: Bool,
        disabledSkillIDs: [String]
    ) {
        self.membersCanDisableSkills = membersCanDisableSkills
        self.allSkillsDisabled = allSkillsDisabled
        self.disabledSkillIDs = disabledSkillIDs
    }

    enum CodingKeys: String, CodingKey {
        case membersCanDisableSkills = "members_can_disable_skills"
        case allSkillsDisabled = "all_skills_disabled"
        case disabledSkillIDs = "disabled_skill_ids"
    }
}

/// `UpdateOrganizationSkillPreferencesRequest` (`typesGenerated.ts:11771`): a
/// sparse update of an organization member's organization skill choices. Nil
/// fields are omitted on the wire.
public struct UpdateOrganizationSkillPreferencesRequest: Codable, Hashable, Sendable {
    public var allSkillsDisabled: Bool?
    public var skills: [String: Bool]?

    public init(allSkillsDisabled: Bool? = nil, skills: [String: Bool]? = nil) {
        self.allSkillsDisabled = allSkillsDisabled
        self.skills = skills
    }

    enum CodingKeys: String, CodingKey {
        case allSkillsDisabled = "all_skills_disabled"
        case skills
    }
}