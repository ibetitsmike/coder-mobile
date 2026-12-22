import CoderModels
import Foundation
import QueryCache
import Synchronization
import Testing
@testable import SettingsFeature

@MainActor
@Suite("General settings (docs/06 section 9.1)")
struct GeneralSettingsTests {
    func preferences(thinking: String = "auto", shortcut: String = "enter") throws -> UserPreferenceSettings {
        try decodeJSON(UserPreferenceSettings.self, [
            "thinking_display_mode": thinking, "shell_tool_display_mode": "auto", "code_diff_display_mode": "auto",
            "collapse_assistant_steps": false, "agent_chat_send_shortcut": shortcut,
        ])
    }

    @Test("A control sends only its own field and keeps the chosen value until the server answers")
    func writesOneField() async throws {
        let log = CallLog()
        let saved = try preferences()
        let updated = try preferences(thinking: "always_collapsed")
        // The write invalidates and refetches, so the server answers with
        // the stored value from then on.
        let server = Mutex(saved)
        let model = GeneralSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.preferences = { server.withLock { $0 } }
            $0.updatePreferences = { request in
                log.append("thinking=\(request.thinkingDisplayMode?.rawValue ?? "nil") shell=\(request.shellToolDisplayMode?.rawValue ?? "nil")")
                server.withLock { $0 = updated }
                return updated
            }
            $0.customPrompt = { UserChatCustomPrompt(customPrompt: "") }
        })
        model.start()
        await until { model.saved != nil }

        model.setThinkingDisplay(.alwaysCollapsed)
        #expect(model.thinkingDisplay == .alwaysCollapsed)
        await until { model.saving.isEmpty }
        #expect(log.calls == ["thinking=always_collapsed shell=nil"])
        #expect(model.saved?.thinkingDisplayMode == .alwaysCollapsed)
    }

    @Test("The collapse switch shows only when the server has the setting")
    func offersCollapseSteps() async throws {
        for hasSetting in [true, false] {
            var saved = try preferences()
            if !hasSetting { saved.collapseAssistantSteps = nil }
            let model = GeneralSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService { [saved] in
                $0.preferences = { saved }
                $0.customPrompt = { UserChatCustomPrompt(customPrompt: "") }
            })
            #expect(!model.offersCollapseSteps)
            model.start()
            await until { model.saved != nil }
            #expect(model.offersCollapseSteps == hasSetting)
        }
    }

    @Test("A failed write reverts the control and shows the web's failure message")
    func failureReverts() async throws {
        let saved = try preferences()
        let model = GeneralSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.preferences = { saved }
            $0.customPrompt = { UserChatCustomPrompt(customPrompt: "") }
        })
        model.start()
        await until { model.saved != nil }

        model.setRequiresModifierToSend(true)
        #expect(model.requiresModifierToSend)
        #expect(model.isDisabled(.sendShortcut))
        await until { model.saving.isEmpty }
        #expect(!model.requiresModifierToSend)
        #expect(model.toast?.text == "Failed to save your keyboard shortcut preference.")
    }

    @Test("Personal instructions save only when changed, and Clear still needs Save")
    func instructions() async throws {
        let log = CallLog()
        let saved = try preferences()
        let model = GeneralSettingsModel(cache: QueryCache(sleep: { _ in }), service: makeService {
            $0.preferences = { saved }
            $0.customPrompt = { UserChatCustomPrompt(customPrompt: "Be brief.") }
            $0.updateCustomPrompt = { text in
                log.append(text)
                return UserChatCustomPrompt(customPrompt: text)
            }
        })
        model.start()
        await until { model.customPrompt != nil }

        let editor = try #require(model.makeInstructionsEditor())
        #expect(!editor.canSave)
        editor.clear()
        #expect(editor.draft.isEmpty)
        #expect(editor.canSave)
        await editor.save()
        #expect(log.calls == [""])
        #expect(!editor.isDirty)
        #expect(editor.showsSaved)
        #expect(model.customPrompt == "")
    }
}
