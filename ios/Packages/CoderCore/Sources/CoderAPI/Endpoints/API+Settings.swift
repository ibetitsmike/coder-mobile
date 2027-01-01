import Foundation
import CoderModels

// Agents user settings endpoints. Builders mirror `API.experimental` and the
// top-level `API` in `site/src/api/api.ts` and keep their parameter order.

extension API {
    /// `getUserPreferenceSettings` (`api.ts:1643-1648`), `GET /api/v2/users/me/preferences`.
    public static func getUserPreferenceSettings() -> APIRequest<UserPreferenceSettings> {
        APIRequest(method: .get, path: "/api/v2/users/me/preferences")
    }

    /// `updateUserPreferenceSettings` (`api.ts:1649-1652`), `PUT /api/v2/users/me/preferences`.
    public static func updateUserPreferenceSettings(request: UpdateUserPreferenceSettingsRequest) -> APIRequest<UserPreferenceSettings> {
        APIRequest.json(.put, "/api/v2/users/me/preferences", body: request)
    }

    /// Newer than the pinned commit (`coder/coder#32987`); `SavedDefaultSchedule` reads the body.
    public static func getUserDefaultWorkspaceSchedule() -> APIRequest<[String: JSONValue]> {
        APIRequest(method: .get, path: "/api/v2/users/me/workspace-schedule")
    }

    /// Newer than the pinned commit (`coder/coder#32987`); `SavedDefaultSchedule` reads the body.
    public static func updateUserDefaultWorkspaceSchedule(_ body: [String: JSONValue]) -> APIRequest<[String: JSONValue]> {
        APIRequest.json(.put, "/api/v2/users/me/workspace-schedule", body: body)
    }

    /// `getUserChatCustomPrompt` (`api.ts:3976-3982`), `GET /api/v2/chats/config/user-prompt`.
    public static func getUserChatCustomPrompt() -> APIRequest<UserChatCustomPrompt> {
        APIRequest(method: .get, path: "/api/v2/chats/config/user-prompt")
    }

    /// `updateUserChatCustomPrompt` (`api.ts:3983-3991`), `PUT /api/v2/chats/config/user-prompt`.
    public static func updateUserChatCustomPrompt(request: UserChatCustomPrompt) -> APIRequest<UserChatCustomPrompt> {
        APIRequest.json(.put, "/api/v2/chats/config/user-prompt", body: request)
    }

    /// `getUserChatCompactionThresholds` (`api.ts:4162-4169`), `GET /api/v2/chats/config/user-compaction-thresholds`.
    public static func getUserChatCompactionThresholds() -> APIRequest<UserChatCompactionThresholds> {
        APIRequest(method: .get, path: "/api/v2/chats/config/user-compaction-thresholds")
    }

    /// `updateUserChatCompactionThreshold` (`api.ts:4170-4179`), `PUT /api/v2/chats/config/user-compaction-thresholds/{modelID}`.
    public static func updateUserChatCompactionThreshold(
        modelID: String,
        request: UpdateUserChatCompactionThresholdRequest
    ) -> APIRequest<UserChatCompactionThreshold> {
        APIRequest.json(.put, "/api/v2/chats/config/user-compaction-thresholds/\(encodeURIComponent(modelID))", body: request)
    }

    /// `deleteUserChatCompactionThreshold` (`api.ts:4180-4186`), `DELETE /api/v2/chats/config/user-compaction-thresholds/{modelID}`.
    public static func deleteUserChatCompactionThreshold(modelID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .delete, path: "/api/v2/chats/config/user-compaction-thresholds/\(encodeURIComponent(modelID))", decoding: .empty)
    }

    /// `getOrganizationChatModelOverrides` (`api.ts:3777-3784`), `GET /api/v2/organizations/{organizationID}/chats/model-overrides`.
    public static func getOrganizationChatModelOverrides(organizationID: String) -> APIRequest<ChatModelOverridesResponse> {
        APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organizationID))/chats/model-overrides")
    }

    /// `updateUserChatPersonalModelOverride` (`api.ts:3874-3884`), `PUT /api/v2/organizations/{organizationID}/members/{user}/chats/model-overrides/{context}`.
    public static func updateUserChatPersonalModelOverride(
        organizationID: String,
        user: String = "me",
        context: ChatPersonalModelOverrideContext,
        request: UpdateUserChatPersonalModelOverrideRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(
            .put,
            "/api/v2/organizations/\(encodeURIComponent(organizationID))/members/\(encodeURIComponent(user))/chats/model-overrides/\(encodeURIComponent(context.rawValue))",
            body: request,
            decoding: .empty
        )
    }

    /// `getUserAIProviderKeyConfigs` (`api.ts:3720-3727`), `GET /api/v2/users/{user}/ai-provider-keys`.
    public static func getUserAIProviderKeyConfigs(user: String = "me") -> APIRequest<[UserAIProviderKeyConfig]> {
        APIRequest(method: .get, path: "/api/v2/users/\(encodeURIComponent(user))/ai-provider-keys")
    }

    /// `upsertUserAIProviderKey` (`api.ts:3729-3739`), `PUT /api/v2/users/{user}/ai-provider-keys/{providerID}`.
    public static func upsertUserAIProviderKey(
        providerID: String,
        request: CreateUserAIProviderKeyRequest,
        user: String = "me"
    ) -> APIRequest<UserAIProviderKeyConfig> {
        APIRequest.json(.put, "/api/v2/users/\(encodeURIComponent(user))/ai-provider-keys/\(encodeURIComponent(providerID))", body: request)
    }

    /// `deleteUserAIProviderKey` (`api.ts:3741-3746`), `DELETE /api/v2/users/{user}/ai-provider-keys/{providerID}`.
    public static func deleteUserAIProviderKey(providerID: String, user: String = "me") -> APIRequest<EmptyResponse> {
        APIRequest(method: .delete, path: "/api/v2/users/\(encodeURIComponent(user))/ai-provider-keys/\(encodeURIComponent(providerID))", decoding: .empty)
    }

    /// `getUserSkills` (`api.ts:4004-4009`), `GET /api/experimental/users/{user}/skills`.
    public static func getUserSkills(user: String) -> APIRequest<[SkillMetadata]> {
        APIRequest(method: .get, path: "/api/experimental/users/\(encodeURIComponent(user))/skills")
    }

    /// `getUserSkillByName` (`api.ts:4011-4019`), `GET /api/experimental/users/{user}/skills/{name}`.
    public static func getUserSkillByName(user: String, name: String) -> APIRequest<Skill> {
        APIRequest(method: .get, path: "/api/experimental/users/\(encodeURIComponent(user))/skills/\(encodeURIComponent(name))")
    }

    /// `createUserSkill` (`api.ts:3993-4002`), `POST /api/experimental/users/{user}/skills`.
    public static func createUserSkill(user: String, request: CreateSkillRequest) -> APIRequest<Skill> {
        APIRequest.json(.post, "/api/experimental/users/\(encodeURIComponent(user))/skills", body: request)
    }

    /// `updateUserSkill` (`api.ts:4021-4031`), `PATCH /api/experimental/users/{user}/skills/{name}`.
    public static func updateUserSkill(user: String, name: String, request: UpdateSkillRequest) -> APIRequest<Skill> {
        APIRequest.json(.patch, "/api/experimental/users/\(encodeURIComponent(user))/skills/\(encodeURIComponent(name))", body: request)
    }

    /// `deleteUserSkill` (`api.ts:4033-4035`), `DELETE /api/experimental/users/{user}/skills/{name}`.
    public static func deleteUserSkill(user: String, name: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .delete, path: "/api/experimental/users/\(encodeURIComponent(user))/skills/\(encodeURIComponent(name))", decoding: .empty)
    }

    /// `getOrganizationSkills` (`api.ts:4048-4055`), `GET /api/experimental/organizations/{organizationID}/skills`.
    public static func getOrganizationSkills(organizationID: String) -> APIRequest<[SkillMetadata]> {
        APIRequest(method: .get, path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/skills")
    }

    /// `getOrganizationSkillByName` (`api.ts:4057-4065`), `GET /api/experimental/organizations/{organizationID}/skills/{name}`.
    public static func getOrganizationSkillByName(organizationID: String, name: String) -> APIRequest<Skill> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/skills/\(encodeURIComponent(name))"
        )
    }

    /// `getOrganizationSkillPreferences` (`api.ts:4138-4147`), `GET /api/experimental/organizations/{organizationID}/members/{user}/skill-preferences`.
    public static func getOrganizationSkillPreferences(
        organizationID: String,
        user: String = "me"
    ) -> APIRequest<OrganizationSkillPreferences> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/members/\(encodeURIComponent(user))/skill-preferences"
        )
    }

    /// `updateOrganizationSkillPreferences` (`api.ts:4149-4160`), `PATCH /api/experimental/organizations/{organizationID}/members/{user}/skill-preferences`.
    public static func updateOrganizationSkillPreferences(
        organizationID: String,
        request: UpdateOrganizationSkillPreferencesRequest,
        user: String = "me"
    ) -> APIRequest<OrganizationSkillPreferences> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/members/\(encodeURIComponent(user))/skill-preferences",
            body: request
        )
    }

    /// `disconnectMCPServerOAuth2` (`api.ts:4353-4361`), `DELETE /api/v2/mcp/servers/{id}/oauth2/disconnect`.
    public static func disconnectMCPServerOAuth2(id: String) -> APIRequest<MCPServerOAuth2DisconnectResponse> {
        APIRequest(method: .delete, path: "/api/v2/mcp/servers/\(encodeURIComponent(id))/oauth2/disconnect")
    }

    /// `mcpServerOAuth2ConnectPath` (`api.ts:394-395`): the URL the web opens in
    /// the browser to start the MCP OAuth2 flow; not an XHR.
    public static func mcpServerOAuth2ConnectPath(organizationID: String, serverID: String) -> String {
        "/api/v2/organizations/\(encodeURIComponent(organizationID))/mcp-servers/\(encodeURIComponent(serverID))/oauth2/connect"
    }

    /// Where the provider sends the browser back to (`mcpServerOAuth2CallbackPath`, `coderd/mcp.go`).
    /// Providers keep it from the first sign-in, so the server takes both prefixes.
    public static func mcpServerOAuth2CallbackPaths(serverID: String) -> [String] {
        ["/api/experimental", "/api/v2"].map { "\($0)/mcp/servers/\(encodeURIComponent(serverID))/oauth2/callback" }
    }
}