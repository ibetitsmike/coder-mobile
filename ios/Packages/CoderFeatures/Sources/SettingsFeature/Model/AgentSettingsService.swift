import CoderAPI
import CoderModels
import Foundation
import SkillsKit

/// What gates the settings rows (docs/06 section 9 table).
public struct AgentSettingsPermissions: Equatable, Sendable {
    /// `editDeploymentConfig` (`site/permissions.json`).
    public var editDeploymentConfig: Bool
    /// `canAccessAnyChatModelConfig` (`modules/permissions/index.ts:18-30`).
    public var anyChatModelConfig: Bool

    public init(editDeploymentConfig: Bool, anyChatModelConfig: Bool) {
        self.editDeploymentConfig = editDeploymentConfig
        self.anyChatModelConfig = anyChatModelConfig
    }

    /// `canAccessCoderAgentsSettings` (`modules/permissions/index.ts:36-45`).
    public var canManageAgents: Bool { editDeploymentConfig || anyChatModelConfig }
}

/// The page an MCP connect web view loads, with the cookies that
/// authenticate it.
public struct MCPConnectSession: Identifiable, Sendable {
    public var server: MCPServerConfig
    public var url: URL
    public var cookies: [HTTPCookie]
    public var id: String { server.id }

    /// Whether the web view reached the server's OAuth2 callback for this
    /// server. Host and API prefix are not compared: the server builds the
    /// redirect from its access URL, and the route is served under
    /// `/api/experimental` as well as `/api/v2`.
    public func isCallback(_ url: URL?) -> Bool {
        url?.path.hasSuffix("/mcp/servers/\(server.id)/oauth2/callback") == true
    }
}

/// The requests behind the Agents settings sections (docs/06 section 9), as
/// closures so the screen harness and tests run without a network.
public struct AgentSettingsService: Sendable {
    public var organizations: @Sendable () async throws -> [Organization]
    /// `user.organization_ids` (`getMemberOrganizations`, `useDashboard.ts:28-32`).
    public var memberOrganizationIDs: @Sendable () async throws -> [String]
    public var permissions: @Sendable () async throws -> AgentSettingsPermissions
    public var preferences: @Sendable () async throws -> UserPreferenceSettings
    public var updatePreferences: @Sendable (UpdateUserPreferenceSettingsRequest) async throws -> UserPreferenceSettings
    public var customPrompt: @Sendable () async throws -> UserChatCustomPrompt
    public var updateCustomPrompt: @Sendable (String) async throws -> UserChatCustomPrompt
    public var chatModels: @Sendable (_ organizationID: String) async throws -> OrganizationChatModelsResponse
    public var personalOverrides: @Sendable (_ organizationID: String) async throws -> UserChatPersonalModelOverridesResponse
    public var updatePersonalOverride: @Sendable (
        _ organizationID: String, ChatPersonalModelOverrideContext, UpdateUserChatPersonalModelOverrideRequest
    ) async throws -> Void
    public var compactionThresholds: @Sendable () async throws -> UserChatCompactionThresholds
    public var updateCompactionThreshold: @Sendable (_ modelID: String, _ percent: Int) async throws -> Void
    public var deleteCompactionThreshold: @Sendable (_ modelID: String) async throws -> Void
    public var organizationModelOverrides: @Sendable (_ organizationID: String) async throws -> ChatModelOverridesResponse
    public var providerKeys: @Sendable () async throws -> [UserAIProviderKeyConfig]
    public var saveProviderKey: @Sendable (_ providerID: String, _ apiKey: String) async throws -> Void
    public var removeProviderKey: @Sendable (_ providerID: String) async throws -> Void
    public var mcpServers: @Sendable (_ organizationID: String) async throws -> [MCPServerConfig]
    public var disconnectMCPServer: @Sendable (_ serverID: String) async throws -> MCPServerOAuth2DisconnectResponse
    public var mcpConnectSession: @Sendable (_ organizationID: String, MCPServerConfig) async throws -> MCPConnectSession
    public var personalSkills: SkillsScope
    public var organizationSkills: @Sendable (_ organizationID: String) async throws -> [SkillMetadata]
    public var organizationSkill: @Sendable (_ organizationID: String, _ name: String) async throws -> Skill
    public var skillPreferences: @Sendable (_ organizationID: String) async throws -> OrganizationSkillPreferences
    public var updateSkillPreferences: @Sendable (
        _ organizationID: String, UpdateOrganizationSkillPreferencesRequest
    ) async throws -> OrganizationSkillPreferences

    public init(
        organizations: @escaping @Sendable () async throws -> [Organization],
        memberOrganizationIDs: @escaping @Sendable () async throws -> [String],
        permissions: @escaping @Sendable () async throws -> AgentSettingsPermissions,
        preferences: @escaping @Sendable () async throws -> UserPreferenceSettings,
        updatePreferences: @escaping @Sendable (UpdateUserPreferenceSettingsRequest) async throws -> UserPreferenceSettings,
        customPrompt: @escaping @Sendable () async throws -> UserChatCustomPrompt,
        updateCustomPrompt: @escaping @Sendable (String) async throws -> UserChatCustomPrompt,
        chatModels: @escaping @Sendable (String) async throws -> OrganizationChatModelsResponse,
        personalOverrides: @escaping @Sendable (String) async throws -> UserChatPersonalModelOverridesResponse,
        updatePersonalOverride: @escaping @Sendable (
            String, ChatPersonalModelOverrideContext, UpdateUserChatPersonalModelOverrideRequest
        ) async throws -> Void,
        compactionThresholds: @escaping @Sendable () async throws -> UserChatCompactionThresholds,
        updateCompactionThreshold: @escaping @Sendable (String, Int) async throws -> Void,
        deleteCompactionThreshold: @escaping @Sendable (String) async throws -> Void,
        organizationModelOverrides: @escaping @Sendable (String) async throws -> ChatModelOverridesResponse,
        providerKeys: @escaping @Sendable () async throws -> [UserAIProviderKeyConfig],
        saveProviderKey: @escaping @Sendable (String, String) async throws -> Void,
        removeProviderKey: @escaping @Sendable (String) async throws -> Void,
        mcpServers: @escaping @Sendable (String) async throws -> [MCPServerConfig],
        disconnectMCPServer: @escaping @Sendable (String) async throws -> MCPServerOAuth2DisconnectResponse,
        mcpConnectSession: @escaping @Sendable (String, MCPServerConfig) async throws -> MCPConnectSession,
        personalSkills: SkillsScope,
        organizationSkills: @escaping @Sendable (String) async throws -> [SkillMetadata],
        organizationSkill: @escaping @Sendable (String, String) async throws -> Skill,
        skillPreferences: @escaping @Sendable (String) async throws -> OrganizationSkillPreferences,
        updateSkillPreferences: @escaping @Sendable (
            String, UpdateOrganizationSkillPreferencesRequest
        ) async throws -> OrganizationSkillPreferences
    ) {
        self.organizations = organizations
        self.memberOrganizationIDs = memberOrganizationIDs
        self.permissions = permissions
        self.preferences = preferences
        self.updatePreferences = updatePreferences
        self.customPrompt = customPrompt
        self.updateCustomPrompt = updateCustomPrompt
        self.chatModels = chatModels
        self.personalOverrides = personalOverrides
        self.updatePersonalOverride = updatePersonalOverride
        self.compactionThresholds = compactionThresholds
        self.updateCompactionThreshold = updateCompactionThreshold
        self.deleteCompactionThreshold = deleteCompactionThreshold
        self.organizationModelOverrides = organizationModelOverrides
        self.providerKeys = providerKeys
        self.saveProviderKey = saveProviderKey
        self.removeProviderKey = removeProviderKey
        self.mcpServers = mcpServers
        self.disconnectMCPServer = disconnectMCPServer
        self.mcpConnectSession = mcpConnectSession
        self.personalSkills = personalSkills
        self.organizationSkills = organizationSkills
        self.organizationSkill = organizationSkill
        self.skillPreferences = skillPreferences
        self.updateSkillPreferences = updateSkillPreferences
    }

    public static func live(client: APIClient) -> AgentSettingsService {
        AgentSettingsService(
            organizations: { try await client.send(API.getOrganizations()) },
            memberOrganizationIDs: { try await client.send(API.getAuthenticatedUser()).organizationIDs },
            permissions: {
                let response = try await client.send(API.checkAuthorization(.agentSettings))
                return AgentSettingsPermissions(
                    editDeploymentConfig: response[AuthorizationRequest.editDeploymentConfigKey] == true,
                    anyChatModelConfig: AuthorizationRequest.chatModelConfigKeys.contains { response[$0] == true }
                )
            },
            preferences: { try await client.send(API.getUserPreferenceSettings()) },
            updatePreferences: { try await client.send(API.updateUserPreferenceSettings(request: $0)) },
            customPrompt: { try await client.send(API.getUserChatCustomPrompt()) },
            updateCustomPrompt: { try await client.send(API.updateUserChatCustomPrompt(request: UserChatCustomPrompt(customPrompt: $0))) },
            chatModels: { try await client.send(API.getChatModels(organizationID: $0)) },
            personalOverrides: { try await client.send(API.getUserChatPersonalModelOverrides(organizationID: $0)) },
            updatePersonalOverride: { organizationID, context, request in
                _ = try await client.send(API.updateUserChatPersonalModelOverride(
                    organizationID: organizationID, context: context, request: request
                ))
            },
            compactionThresholds: { try await client.send(API.getUserChatCompactionThresholds()) },
            updateCompactionThreshold: { modelID, percent in
                _ = try await client.send(API.updateUserChatCompactionThreshold(
                    modelID: modelID, request: UpdateUserChatCompactionThresholdRequest(thresholdPercent: percent)
                ))
            },
            deleteCompactionThreshold: { _ = try await client.send(API.deleteUserChatCompactionThreshold(modelID: $0)) },
            organizationModelOverrides: { try await client.send(API.getOrganizationChatModelOverrides(organizationID: $0)) },
            providerKeys: { try await client.send(API.getUserAIProviderKeyConfigs()) },
            saveProviderKey: { providerID, apiKey in
                _ = try await client.send(API.upsertUserAIProviderKey(
                    providerID: providerID, request: CreateUserAIProviderKeyRequest(apiKey: apiKey)
                ))
            },
            removeProviderKey: { _ = try await client.send(API.deleteUserAIProviderKey(providerID: $0)) },
            mcpServers: { try await client.send(API.getMCPServerConfigs(organizationID: $0)) },
            disconnectMCPServer: { try await client.send(API.disconnectMCPServerOAuth2(id: $0)) },
            mcpConnectSession: { organizationID, server in
                let path = API.mcpServerOAuth2ConnectPath(organizationID: organizationID, serverID: server.id)
                let cookies = try await client.sessionCookies()
                return MCPConnectSession(server: server, url: client.baseURL.appending(path: path), cookies: cookies)
            },
            personalSkills: SkillsScope(
                list: { try await client.send(API.getUserSkills(user: "me")) },
                detail: { try await client.send(API.getUserSkillByName(user: "me", name: $0)) },
                create: { try await client.send(API.createUserSkill(user: "me", request: $0)) },
                update: { name, request in try await client.send(API.updateUserSkill(user: "me", name: name, request: request)) },
                remove: { _ = try await client.send(API.deleteUserSkill(user: "me", name: $0)) }
            ),
            organizationSkills: { try await client.send(API.getOrganizationSkills(organizationID: $0)) },
            organizationSkill: { organizationID, name in
                try await client.send(API.getOrganizationSkillByName(organizationID: organizationID, name: name))
            },
            skillPreferences: { try await client.send(API.getOrganizationSkillPreferences(organizationID: $0)) },
            updateSkillPreferences: { organizationID, request in
                try await client.send(API.updateOrganizationSkillPreferences(organizationID: organizationID, request: request))
            }
        )
    }
}
