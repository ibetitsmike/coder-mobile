import Foundation
import Testing
@testable import CoderModels

@Suite("Settings types decode")
struct SettingsDecodingTests {
    @Test("UserPreferenceSettings decodes every field and tolerates a new mode")
    func preferences() throws {
        let json = #"""
        {"thinking_display_mode":"preview","shell_tool_display_mode":"auto",
         "code_diff_display_mode":"always_collapsed","collapse_assistant_steps":true,
         "agent_chat_send_shortcut":"enter"}
        """#
        let settings = try WireJSON.decoder.decode(UserPreferenceSettings.self, from: Data(json.utf8))
        #expect(settings.thinkingDisplayMode == .preview)
        #expect(settings.shellToolDisplayMode == .auto)
        #expect(settings.codeDiffDisplayMode == .alwaysCollapsed)
        #expect(settings.collapseAssistantSteps == true)
        #expect(settings.agentChatSendShortcut == .enter)
        #expect(settings.chatOverviewSectionOrder == nil)
        #expect(settings.favoriteModelIDs == nil)
    }

    @Test("Preferences decode from a server without collapse_assistant_steps")
    func preferencesWithoutCollapse() throws {
        let json = #"""
        {"thinking_display_mode":"auto","shell_tool_display_mode":"auto","code_diff_display_mode":"auto",
         "agent_chat_send_shortcut":"enter","agent_chat_overview_open":true,
         "chat_overview_section_order":[],"favorite_model_ids":[]}
        """#
        let settings = try WireJSON.decoder.decode(UserPreferenceSettings.self, from: Data(json.utf8))
        #expect(settings.collapseAssistantSteps == nil)
        #expect(settings.agentChatSendShortcut == .enter)
    }

    @Test("Unknown display modes and shortcuts decode as unknown values")
    func unknownEnumValues() throws {
        let json = #"""
        {"thinking_display_mode":"holographic","shell_tool_display_mode":"sometimes",
         "code_diff_display_mode":"auto","collapse_assistant_steps":false,
         "agent_chat_send_shortcut":"caps_lock"}
        """#
        let settings = try WireJSON.decoder.decode(UserPreferenceSettings.self, from: Data(json.utf8))
        #expect(settings.thinkingDisplayMode == .unknown("holographic"))
        #expect(settings.shellToolDisplayMode == .unknown("sometimes"))
        #expect(settings.agentChatSendShortcut == .unknown("caps_lock"))
        #expect(!settings.thinkingDisplayMode.isKnown)
        #expect(settings.agentChatSendShortcut.isKnown == false)
    }

    @Test("UserAIProviderKeyConfig decodes the provider summary without key material")
    func providerKeyConfig() throws {
        let json = #"""
        {"provider":{"id":"prov-1","type":"openai-compat","name":"openai","display_name":"OpenAI",
          "icon":"/icon/openai.svg","enabled":true,"deleted":false},
         "has_user_api_key":true,"has_provider_api_key":false,"byok_enabled":true}
        """#
        let config = try WireJSON.decoder.decode(UserAIProviderKeyConfig.self, from: Data(json.utf8))
        #expect(config.provider.type == .openaiCompat)
        #expect(config.provider.displayName == "OpenAI")
        #expect(config.hasUserAPIKey)
        #expect(!config.hasProviderAPIKey)
        #expect(config.byokEnabled)
    }

    @Test("OrganizationSkillPreferences decodes the member's skill choices")
    func skillPreferences() throws {
        let json = #"""
        {"members_can_disable_skills":true,"all_skills_disabled":false,
         "disabled_skill_ids":["skill-1","skill-2"]}
        """#
        let preferences = try WireJSON.decoder.decode(OrganizationSkillPreferences.self, from: Data(json.utf8))
        #expect(preferences.membersCanDisableSkills)
        #expect(!preferences.allSkillsDisabled)
        #expect(preferences.disabledSkillIDs == ["skill-1", "skill-2"])
    }

    @Test("UserChatCompactionThresholds decodes each per-model threshold")
    func compactionThresholds() throws {
        let json = #"""
        {"thresholds":[{"model_config_id":"model-7","threshold_percent":80},
          {"model_config_id":"model-9","threshold_percent":50}]}
        """#
        let thresholds = try WireJSON.decoder.decode(UserChatCompactionThresholds.self, from: Data(json.utf8))
        #expect(thresholds.thresholds.count == 2)
        #expect(thresholds.thresholds[0] == UserChatCompactionThreshold(modelConfigID: "model-7", thresholdPercent: 80))
        #expect(thresholds.thresholds[1].thresholdPercent == 50)
    }
}