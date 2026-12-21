import CoderModels
@testable import ConversationFeature
import Foundation
import Testing

@Suite("Display preferences in the transcript (docs/07 sections 4.3 and 5)")
@MainActor
struct DisplayModeTests {
    private func preferences(
        thinking: ThinkingDisplayMode = .auto,
        shell: AgentDisplayMode = .alwaysCollapsed,
        diff: AgentDisplayMode = .auto
    ) -> UserPreferenceSettings {
        UserPreferenceSettings(
            thinkingDisplayMode: thinking, shellToolDisplayMode: shell, codeDiffDisplayMode: diff,
            collapseAssistantSteps: false, agentChatSendShortcut: .enter
        )
    }

    @Test func withoutPreferencesTheWebDefaultsStay() {
        var context = ToolPresentationContext()
        context.apply(nil)
        #expect(context.thinkingDisplayMode == .auto)
        #expect(context.shellDisplayMode == .alwaysCollapsed)
        #expect(context.codeDiffDisplayMode == .auto)
    }

    @Test func eachModeReachesTheContext() {
        var context = ToolPresentationContext()
        context.apply(preferences(thinking: .preview, shell: .alwaysExpanded, diff: .alwaysCollapsed))
        #expect(context.thinkingDisplayMode == .preview)
        #expect(context.shellDisplayMode == .alwaysExpanded)
        #expect(context.codeDiffDisplayMode == .alwaysCollapsed)
        context.apply(preferences(thinking: .alwaysCollapsed, shell: .auto, diff: .alwaysExpanded))
        #expect(context.thinkingDisplayMode == .alwaysCollapsed)
        #expect(context.shellDisplayMode == .auto)
        #expect(context.codeDiffDisplayMode == .alwaysExpanded)
        context.apply(preferences(thinking: .alwaysExpanded))
        #expect(context.thinkingDisplayMode == .alwaysExpanded)
    }

    @Test func unknownModesDecodeAndKeepTheDefaults() throws {
        let json = Data("""
        {"thinking_display_mode":"sideways","shell_tool_display_mode":"folded","code_diff_display_mode":"",
         "collapse_assistant_steps":false,"agent_chat_send_shortcut":"enter"}
        """.utf8)
        let decoded = try WireJSON.decoder.decode(UserPreferenceSettings.self, from: json)
        var context = ToolPresentationContext()
        context.apply(decoded)
        #expect(context.thinkingDisplayMode == .auto)
        #expect(context.shellDisplayMode == .alwaysCollapsed)
        #expect(context.codeDiffDisplayMode == .auto)
    }

    @Test(arguments: [
        (ThinkingDisclosureMode.auto, false, true),
        (.preview, false, true),
        (.alwaysExpanded, true, true),
        (.alwaysCollapsed, false, false),
    ])
    func thinkingOpensPerMode(mode: ThinkingDisclosureMode, opensWhenDone: Bool, opensWhileStreaming: Bool) {
        #expect(thinkingOpensByDefault(mode, isStreaming: false) == opensWhenDone)
        #expect(thinkingOpensByDefault(mode, isStreaming: true) == opensWhileStreaming)
    }

    @Test func onlyAutoAndPreviewDropTheTogglesWhenStreamingChanges() {
        #expect(thinkingTogglesResetOnStreamingChange(.auto))
        #expect(thinkingTogglesResetOnStreamingChange(.preview))
        #expect(!thinkingTogglesResetOnStreamingChange(.alwaysExpanded))
        #expect(!thinkingTogglesResetOnStreamingChange(.alwaysCollapsed))
    }

    @Test func thePreviewIsCappedOnlyWhileStreamingWithoutAToggle() {
        #expect(thinkingPreviewIsCapped(.preview, isStreaming: true, override: nil))
        #expect(!thinkingPreviewIsCapped(.preview, isStreaming: true, override: true))
        #expect(!thinkingPreviewIsCapped(.preview, isStreaming: false, override: nil))
        #expect(!thinkingPreviewIsCapped(.auto, isStreaming: true, override: nil))
    }

    @Test func aChangeInSettingsReachesAnOpenChat() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences() }
        #expect(fixture.conversation.transcript?.displayPreferences == preferences())

        let changed = preferences(thinking: .alwaysExpanded, shell: .alwaysExpanded, diff: .alwaysCollapsed)
        fixture.cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in changed }
        let transcript = try #require(fixture.conversation.transcript)
        #expect(transcript.displayPreferences == changed)
        var context = ToolPresentationContext()
        context.apply(transcript.displayPreferences)
        #expect(context.thinkingDisplayMode == .alwaysExpanded)
        #expect(context.shellDisplayMode == .alwaysExpanded)
        #expect(context.codeDiffDisplayMode == .alwaysCollapsed)
    }
}
