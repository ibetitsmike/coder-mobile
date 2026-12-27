import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Settings request builders")
struct SettingsRequestTests {
    let organizationID = "9f1c2b3a-4d5e-4678-9abc-def012345678"
    let serverID = "mcp-1a2b3c"
    let modelConfigID = "model-7"
    let base = "https://coder.example.com"

    // User preferences

    @Test("getUserPreferenceSettings reads the user's chat preferences")
    func getPreferences() {
        expectGolden(
            API.getUserPreferenceSettings(),
            method: "GET",
            url: "\(base)/api/v2/users/me/preferences"
        )
    }

    @Test("updateUserPreferenceSettings sends only the changed fields")
    func updatePreferencesSingleField() {
        expectGolden(
            API.updateUserPreferenceSettings(
                request: UpdateUserPreferenceSettingsRequest(thinkingDisplayMode: .preview)
            ),
            method: "PUT",
            url: "\(base)/api/v2/users/me/preferences",
            body: #"{"thinking_display_mode":"preview"}"#
        )
    }

    @Test("updateUserPreferenceSettings sends every field when all are set")
    func updatePreferencesAllFields() {
        expectGolden(
            API.updateUserPreferenceSettings(
                request: UpdateUserPreferenceSettingsRequest(
                    thinkingDisplayMode: .auto,
                    shellToolDisplayMode: .alwaysExpanded,
                    codeDiffDisplayMode: .alwaysCollapsed,
                    agentChatSendShortcut: .modifierEnter,
                    chatOverviewSectionOrder: ["subagents", "repositories"],
                    favoriteModelIDs: []
                )
            ),
            method: "PUT",
            url: "\(base)/api/v2/users/me/preferences",
            body: #"{"agent_chat_send_shortcut":"modifier_enter","chat_overview_section_order":["subagents","repositories"],"code_diff_display_mode":"always_collapsed","favorite_model_ids":[],"shell_tool_display_mode":"always_expanded","thinking_display_mode":"auto"}"#
        )
    }

    @Test("getUserDefaultWorkspaceSchedule reads the account schedule")
    func getDefaultWorkspaceSchedule() {
        expectGolden(
            API.getUserDefaultWorkspaceSchedule(),
            method: "GET",
            url: "\(base)/api/v2/users/me/workspace-schedule"
        )
    }

    @Test("updateUserDefaultWorkspaceSchedule sends the raw schedule body")
    func updateDefaultWorkspaceSchedule() {
        expectGolden(
            API.updateUserDefaultWorkspaceSchedule([
                "autostart_schedule": .string("CRON_TZ=UTC 30 9 * * 1-5"),
                "ttl_ms": .number(28_800_000),
                "later": .bool(true)
            ]),
            method: "PUT",
            url: "\(base)/api/v2/users/me/workspace-schedule",
            body: #"{"autostart_schedule":"CRON_TZ=UTC 30 9 * * 1-5","ttl_ms":28800000,"later":true}"#
        )
    }

    // Personal instructions

    @Test("getUserChatCustomPrompt reads personal instructions")
    func getCustomPrompt() {
        expectGolden(
            API.getUserChatCustomPrompt(),
            method: "GET",
            url: "\(base)/api/v2/chats/config/user-prompt"
        )
    }

    @Test("updateUserChatCustomPrompt sends the custom prompt")
    func updateCustomPrompt() {
        expectGolden(
            API.updateUserChatCustomPrompt(request: UserChatCustomPrompt(customPrompt: "Be terse")),
            method: "PUT",
            url: "\(base)/api/v2/chats/config/user-prompt",
            body: #"{"custom_prompt":"Be terse"}"#
        )
    }

    // Compaction thresholds

    @Test("getUserChatCompactionThresholds lists per-model thresholds")
    func getThresholds() {
        expectGolden(
            API.getUserChatCompactionThresholds(),
            method: "GET",
            url: "\(base)/api/v2/chats/config/user-compaction-thresholds"
        )
    }

    @Test("updateUserChatCompactionThreshold encodes the model ID")
    func updateThreshold() {
        expectGolden(
            API.updateUserChatCompactionThreshold(
                modelID: modelConfigID,
                request: UpdateUserChatCompactionThresholdRequest(thresholdPercent: 80)
            ),
            method: "PUT",
            url: "\(base)/api/v2/chats/config/user-compaction-thresholds/\(modelConfigID)",
            body: #"{"threshold_percent":80}"#
        )
    }

    @Test("deleteUserChatCompactionThreshold expects no body")
    func deleteThreshold() {
        expectGolden(
            API.deleteUserChatCompactionThreshold(modelID: modelConfigID),
            method: "DELETE",
            url: "\(base)/api/v2/chats/config/user-compaction-thresholds/\(modelConfigID)"
        )
    }

    // Model overrides

    @Test("getOrganizationChatModelOverrides lists the organization overrides")
    func getOrgOverrides() {
        expectGolden(
            API.getOrganizationChatModelOverrides(organizationID: organizationID),
            method: "GET",
            url: "\(base)/api/v2/organizations/\(organizationID)/chats/model-overrides"
        )
    }

    @Test("updateUserChatPersonalModelOverride sends mode, model and effort, and expects no body back")
    func updatePersonalOverride() {
        expectGolden(
            API.updateUserChatPersonalModelOverride(
                organizationID: organizationID,
                context: .general,
                request: UpdateUserChatPersonalModelOverrideRequest(
                    mode: .model,
                    modelConfigID: modelConfigID,
                    reasoningEffort: "high"
                )
            ),
            method: "PUT",
            url: "\(base)/api/v2/organizations/\(organizationID)/members/me/chats/model-overrides/general",
            body: #"{"mode":"model","model_config_id":"model-7","reasoning_effort":"high"}"#
        )
    }

    @Test("updateUserChatPersonalModelOverride omits a nil reasoning effort and defaults the user to me")
    func updatePersonalOverrideNoEffort() {
        expectGolden(
            API.updateUserChatPersonalModelOverride(
                organizationID: organizationID,
                context: .root,
                request: UpdateUserChatPersonalModelOverrideRequest(
                    mode: .deploymentDefault,
                    modelConfigID: modelConfigID
                )
            ),
            method: "PUT",
            url: "\(base)/api/v2/organizations/\(organizationID)/members/me/chats/model-overrides/root",
            body: #"{"mode":"deployment_default","model_config_id":"model-7"}"#
        )
    }

    // Provider keys

    @Test("getUserAIProviderKeyConfigs defaults the user to me")
    func getProviderKeys() {
        expectGolden(
            API.getUserAIProviderKeyConfigs(),
            method: "GET",
            url: "\(base)/api/v2/users/me/ai-provider-keys"
        )
    }

    @Test("upsertUserAIProviderKey sends the api key")
    func upsertProviderKey() {
        expectGolden(
            API.upsertUserAIProviderKey(
                providerID: "openrouter",
                request: CreateUserAIProviderKeyRequest(apiKey: "sk-or-1")
            ),
            method: "PUT",
            url: "\(base)/api/v2/users/me/ai-provider-keys/openrouter",
            body: #"{"api_key":"sk-or-1"}"#
        )
    }

    @Test("upsertUserAIProviderKey encodes an explicit user")
    func upsertProviderKeyOtherUser() {
        expectGolden(
            API.upsertUserAIProviderKey(
                providerID: "anthropic",
                request: CreateUserAIProviderKeyRequest(apiKey: "k"),
                user: "jordan"
            ),
            method: "PUT",
            url: "\(base)/api/v2/users/jordan/ai-provider-keys/anthropic",
            body: #"{"api_key":"k"}"#
        )
    }

    @Test("deleteUserAIProviderKey expects no body")
    func deleteProviderKey() {
        expectGolden(
            API.deleteUserAIProviderKey(providerID: "openrouter"),
            method: "DELETE",
            url: "\(base)/api/v2/users/me/ai-provider-keys/openrouter"
        )
    }

    // Skills

    @Test("getUserSkills lists the user's skills")
    func getUserSkillsList() {
        expectGolden(
            API.getUserSkills(user: "me"),
            method: "GET",
            url: "\(base)/api/experimental/users/me/skills"
        )
    }

    @Test("getUserSkillByName encodes the skill name")
    func getUserSkill() {
        expectGolden(
            API.getUserSkillByName(user: "me", name: "code%20review"),
            method: "GET",
            url: "\(base)/api/experimental/users/me/skills/code%2520review"
        )
    }

    @Test("createUserSkill posts the create request")
    func createUserSkillRequest() {
        expectGolden(
            API.createUserSkill(
                user: "me",
                request: CreateSkillRequest(content: "My skill body", displayName: "My skill")
            ),
            method: "POST",
            url: "\(base)/api/experimental/users/me/skills",
            body: #"{"content":"My skill body","display_name":"My skill"}"#
        )
    }

    @Test("updateUserSkill patches the skill")
    func updateUserSkill() {
        expectGolden(
            API.updateUserSkill(
                user: "jordan",
                name: "my-skill",
                request: UpdateSkillRequest(enabled: false)
            ),
            method: "PATCH",
            url: "\(base)/api/experimental/users/jordan/skills/my-skill",
            body: #"{"enabled":false}"#
        )
    }

    @Test("deleteUserSkill expects no body")
    func deleteUserSkill() {
        expectGolden(
            API.deleteUserSkill(user: "me", name: "my-skill"),
            method: "DELETE",
            url: "\(base)/api/experimental/users/me/skills/my-skill"
        )
    }

    @Test("getOrganizationSkills lists organization skills")
    func getOrgSkills() {
        expectGolden(
            API.getOrganizationSkills(organizationID: organizationID),
            method: "GET",
            url: "\(base)/api/experimental/organizations/\(organizationID)/skills"
        )
    }

    @Test("getOrganizationSkillPreferences defaults the user to me")
    func getSkillPreferences() {
        expectGolden(
            API.getOrganizationSkillPreferences(organizationID: organizationID),
            method: "GET",
            url: "\(base)/api/experimental/organizations/\(organizationID)/members/me/skill-preferences"
        )
    }

    @Test("updateOrganizationSkillPreferences sends a sparse patch")
    func updateSkillPreferencesSparse() {
        expectGolden(
            API.updateOrganizationSkillPreferences(
                organizationID: organizationID,
                request: UpdateOrganizationSkillPreferencesRequest(skills: ["skill-1": false])
            ),
            method: "PATCH",
            url: "\(base)/api/experimental/organizations/\(organizationID)/members/me/skill-preferences",
            body: #"{"skills":{"skill-1":false}}"#
        )
    }

    @Test("updateOrganizationSkillPreferences sends both fields when set")
    func updateSkillPreferencesAll() {
        expectGolden(
            API.updateOrganizationSkillPreferences(
                organizationID: organizationID,
                request: UpdateOrganizationSkillPreferencesRequest(allSkillsDisabled: true, skills: ["skill-1": true]),
                user: "jordan"
            ),
            method: "PATCH",
            url: "\(base)/api/experimental/organizations/\(organizationID)/members/jordan/skill-preferences",
            body: #"{"all_skills_disabled":true,"skills":{"skill-1":true}}"#
        )
    }

    // MCP OAuth2

    @Test("disconnectMCPServerOAuth2 uses the deployment-scoped disconnect path")
    func disconnectMCP() {
        expectGolden(
            API.disconnectMCPServerOAuth2(id: serverID),
            method: "DELETE",
            url: "\(base)/api/v2/mcp/servers/\(serverID)/oauth2/disconnect"
        )
    }

    @Test("mcpServerOAuth2ConnectPath builds the browser connect URL")
    func connectPath() {
        #expect(
            API.mcpServerOAuth2ConnectPath(organizationID: organizationID, serverID: serverID)
                == "/api/v2/organizations/\(organizationID)/mcp-servers/\(serverID)/oauth2/connect"
        )
    }
}