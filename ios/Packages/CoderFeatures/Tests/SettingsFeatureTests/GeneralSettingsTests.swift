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
            "agent_chat_send_shortcut": shortcut,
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

    @Test("Personal instructions that are not saved open again until they are discarded")
    func keepsUnsavedInstructions() async throws {
        let drafts = SettingsDrafts(), cache = QueryCache(sleep: { _ in })
        let service = makeService { $0.customPrompt = { UserChatCustomPrompt(customPrompt: "Be terse.") } }
        func page() -> GeneralSettingsModel { GeneralSettingsModel(cache: cache, service: service, drafts: drafts) }
        let first = page()
        first.start()
        await until { first.customPrompt != nil }

        let editor = try #require(first.makeInstructionsEditor())
        editor.draft = "Be kind."
        #expect(page().makeInstructionsEditor() == editor)
        editor.discard()
        #expect(try #require(page().makeInstructionsEditor()).draft == "Be terse.")
    }
}
