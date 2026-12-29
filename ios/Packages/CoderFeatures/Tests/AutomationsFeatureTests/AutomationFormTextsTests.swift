import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private func formTextAutomation() throws -> Automation {
    try WireJSON.decoder.decode(Automation.self, from: JSONSerialization.data(withJSONObject: [
        "id": "0f000000-0000-4000-8000-000000000001",
        "organization_id": "0a000000-0000-4000-8000-000000000001",
        "owner_id": "0b000000-0000-4000-8000-000000000001",
        "name": "Name", "prompt": "Prompt", "kind": "schedule", "enabled": true,
        "target_mode": "new_chat", "new_chat_model_config_id": NSNull(), "project_id": NSNull(),
        "schedule_cron": "0 9 * * 1-5", "schedule_time_zone": "UTC",
    ]))
}

@MainActor
@Suite("Automation form texts")
struct AutomationFormTextsTests {
    private let texts = AutomationTexts(
        locale: Locale(identifier: "en_US"), deviceTimeZone: TimeZone(identifier: "UTC")!
    )

    @Test("Every problem has its form text") func problems() {
        let cases: [(AutomationFormProblem, String)] = [
            (.nameMissing, "Enter a name."),
            (.nameLong, "Use at most 128 characters."),
            (.promptMissing, "Enter a prompt."),
            (.promptLong, "The prompt is too long. It can have 131,072 bytes."),
            (.zeroCharacter, "Remove the zero character."),
            (.daysMissing, "Choose at least one day."),
            (.fiveFields, "Enter five fields."),
            (.zoneMissing, "Choose a time zone."),
            (.modelMissing, "Choose a model."),
            (.chatMissing, "Choose a chat."),
            (.organizationMissing, "Choose an organization."),
        ]
        for (problem, expected) in cases {
            #expect(texts.problem(problem) == expected)
        }
    }

    @Test("Field labels and saved reports use the page order") func fieldsAndSavedReports() {
        let fields: [(AutomationField, String)] = [
            (.name, "Name"), (.prompt, "Prompt"), (.organization, "Organization"),
            (.schedule, "Schedule"), (.timeZone, "Time zone"), (.model, "Model"),
            (.project, "Project"), (.chat, "Chat"),
        ]
        for (field, expected) in fields {
            #expect(texts.field(field) == expected)
        }
        let all = Set(fields.map { $0.0 })
        #expect(texts.savedReport(missing: all, isPaused: false, name: "Morning") ==
            "Not saved: Name, Prompt, Organization, Schedule, Time zone, Model, Project, Chat.")
        #expect(texts.savedReport(missing: [], isPaused: false, name: "Morning") == nil)
        #expect(texts.savedReport(missing: [], isPaused: true, name: "Morning") ==
            "Morning is paused now.")
        #expect(texts.savedReport(missing: [.prompt, .name], isPaused: true, name: "Morning") ==
            "Not saved: Name, Prompt. Morning is paused now.")
    }

    @Test("Save results use server text or the form fallback") func saveResults() throws {
        #expect(texts.saveResult(nil, isCreating: true, name: "Name") == nil)
        let saved = AutomationSaveResult.saved(
            try formTextAutomation(), missing: [], isPaused: false
        )
        #expect(texts.saveResult(saved, isCreating: false, name: "Name") == nil)
        let cases: [(AutomationSaveResult, Bool, String)] = [
            (.notSaved(message: nil, detail: nil), true, "Could not create the automation."),
            (.notSaved(message: " ", detail: "\t"), false, "Could not save the automation."),
            (.notSaved(message: "Bad", detail: "Detail"), false, "Bad Detail"),
            (.notSaved(message: "Bad", detail: nil), true, "Bad"),
            (.notSaved(message: nil, detail: "Detail"), false, "Detail"),
            (.notYet, false, "The connection was lost. The changes are not saved so far."),
            (.mayExist, true, "The connection was lost. The automation may exist. Look at the list before another try."),
            (.lost, false, "The connection was lost. Check whether the changes were saved."),
            (.gone, false, "Old name does not exist any more."),
            (.unavailable, false, "Automations are not available on this deployment."),
        ]
        for (result, creating, expected) in cases {
            let name = result == .gone ? "Old name" : "Name"
            #expect(texts.saveResult(result, isCreating: creating, name: name) == expected)
        }
    }
}
