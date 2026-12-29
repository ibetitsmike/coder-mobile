import CoderModels
import CoderTestSupport
import Foundation
import Testing

private struct AutomationFormContract: Decodable {
    struct ScheduleCase: Decodable {
        let cron: String
        let text: String?
        let form: ScheduleForm?
    }
    struct ScheduleForm: Decodable {
        let days: [String]
        let time: String
    }
    struct SavedCase: Decodable {
        let name: String
        let sent: [String: JSONValue]
        let answer: [String: JSONValue]
        let missing: [String]
    }
    let schedules: [ScheduleCase]
    let saved: [SavedCase]
}

private func loadAutomationFormContract() throws -> AutomationFormContract {
    let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/automations.json"))
    return try JSONDecoder().decode(AutomationFormContract.self, from: data)
}

private func validAutomationForm() -> AutomationForm {
    var form = AutomationForm.new(organizationID: "org", timeZone: "UTC")
    form.name = "Name"
    form.prompt = "Prompt"
    form.modelID = "model"
    return form
}

private func modified(
    _ form: AutomationForm,
    _ update: (inout AutomationForm) -> Void
) -> AutomationForm {
    var result = form
    update(&result)
    return result
}

private func decodeAutomationFormAnswer(_ values: [String: JSONValue]) throws -> Automation {
    var row = values
    row["id"] = .string("0f000000-0000-4000-8000-000000000001")
    row["organization_id"] = .string("0a000000-0000-4000-8000-000000000001")
    row["owner_id"] = .string("0b000000-0000-4000-8000-000000000001")
    return try JSONDecoder().decode(Automation.self, from: JSONEncoder().encode(row))
}

@Suite("Automation form")
struct AutomationFormTests {
    @Test("Schedule fixtures round trip through the form")
    func schedules() throws {
        let fixture = try loadAutomationFormContract()
        #expect(!fixture.schedules.isEmpty)
        for testCase in fixture.schedules {
            let entry = AutomationScheduleEntry(cron: testCase.cron)
            let comment = Comment(rawValue: testCase.cron)
            if let form = testCase.form {
                #expect(!entry.isCustom, comment)
                #expect(entry.text.isEmpty, comment)
                let days = try Set(form.days.map { try #require(Weekday(rawValue: $0)) })
                #expect(entry.days == days, comment)
                let time = try form.time.split(separator: ":").map { try #require(Int($0)) }
                #expect(entry.time == ClockTime(hour: time[0], minute: time[1]), comment)
                #expect(AutomationScheduleEntry(cron: entry.cron) == entry, comment)
            } else {
                #expect(entry.isCustom, comment)
                #expect(entry.days.isEmpty, comment)
                #expect(entry.time == ClockTime(hour: 0, minute: 0), comment)
                #expect(entry.text == testCase.cron, comment)
                let expected = testCase.cron.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                #expect(entry.cron == expected, comment)
                #expect(AutomationScheduleEntry(cron: entry.cron).cron == entry.cron, comment)
            }
        }
        let custom = AutomationScheduleEntry(cron: "  0  9 * *   1-5 ")
        #expect(custom.cron == "0 9 * * 1-5")
        let ordered = AutomationScheduleEntry(
            isCustom: false,
            days: [.saturday, .sunday, .monday],
            time: ClockTime(hour: 8, minute: 5),
            text: ""
        )
        #expect(ordered.cron == "5 8 * * 0,1,6")
    }

    @Test("Saved fixtures use the server form")
    func savedSettings() throws {
        let fixture = try loadAutomationFormContract()
        for testCase in fixture.saved {
            let answer = try decodeAutomationFormAnswer(testCase.answer)
            let expected = Set(try testCase.missing.map { try #require(AutomationField(rawValue: $0)) })
            #expect(
                AutomationForm.missingSettings(sent: testCase.sent, answer: answer) == expected,
                Comment(rawValue: testCase.name)
            )
        }
        let answer = try decodeAutomationFormAnswer([:])
        let sent: [String: JSONValue] = [
            "name": .null, "prompt": .string(""), "schedule_cron": .null,
            "schedule_time_zone": .null, "new_chat_model_config_id": .null,
            "project_id": .null, "target_chat_id": .null,
        ]
        #expect(AutomationForm.missingSettings(sent: sent, answer: answer).isEmpty)
    }

    @Test("Every validation problem and Unicode limit")
    func validation() {
        #expect(validAutomationForm().problems(kind: .schedule).isEmpty)
        let cases: [(AutomationForm, AutomationField, AutomationFormProblem)] = [
            (modified(validAutomationForm()) { $0.name = " " }, .name, .nameMissing),
            (modified(validAutomationForm()) { $0.name = String(repeating: "😀", count: 129) }, .name, .nameLong),
            (modified(validAutomationForm()) { $0.prompt = " " }, .prompt, .promptMissing),
            (modified(validAutomationForm()) { $0.prompt = String(repeating: "é", count: 65_537) }, .prompt, .promptLong),
            (modified(validAutomationForm()) { $0.name = "a\0b" }, .name, .zeroCharacter),
            (modified(validAutomationForm()) { $0.prompt = "a\0b" }, .prompt, .zeroCharacter),
            (modified(validAutomationForm()) {
                $0.schedule = AutomationScheduleEntry(isCustom: false, days: [], time: ClockTime(hour: 9, minute: 0), text: "")
            }, .schedule, .daysMissing),
            (modified(validAutomationForm()) { $0.schedule = AutomationScheduleEntry(cron: "0 9 * *") }, .schedule, .fiveFields),
            (modified(validAutomationForm()) { $0.timeZone = " " }, .timeZone, .zoneMissing),
            (modified(validAutomationForm()) { $0.modelID = nil }, .model, .modelMissing),
            (modified(validAutomationForm()) { $0.mode = .existingChat; $0.chatID = nil }, .chat, .chatMissing),
            (modified(validAutomationForm()) { $0.organizationID = " " }, .organization, .organizationMissing),
        ]
        for (form, field, problem) in cases {
            #expect(form.problems(kind: .schedule)[field] == problem, Comment(rawValue: field.rawValue))
        }
        var name = validAutomationForm()
        name.name = String(repeating: "😀", count: 128)
        #expect(name.problems(kind: .schedule).isEmpty)
        name.name = String(repeating: "😀", count: 129)
        #expect(name.problems(kind: .schedule)[.name] == .nameLong)
        var prompt = validAutomationForm()
        prompt.prompt = String(repeating: "é", count: 65_536)
        #expect(prompt.problems(kind: .schedule).isEmpty)
        prompt.prompt = String(repeating: "é", count: 65_537)
        #expect(prompt.problems(kind: .schedule)[.prompt] == .promptLong)
    }

    @Test("Events ignore schedule and target validation")
    func eventValidation() {
        var form = validAutomationForm()
        form.organizationID = ""
        form.timeZone = ""
        form.schedule = AutomationScheduleEntry(cron: "bad")
        form.mode = .existingChat
        form.chatID = nil
        #expect(form.problems(kind: .event).isEmpty)
        form.name = " "
        #expect(form.problems(kind: .event)[.name] == .nameMissing)
        form.name = "Name"
        form.prompt = " "
        #expect(form.problems(kind: .event)[.prompt] == .promptMissing)
    }

    @Test("Create body selects only the target")
    func createBody() {
        let newChat = modified(validAutomationForm()) {
            $0.name = "  Name  "
            $0.projectID = nil
        }
        let body = newChat.createBody()
        #expect(body["name"] == .string("Name"))
        #expect(body["target_mode"] == .string("new_chat"))
        #expect(body["new_chat_model_config_id"] == .string("model"))
        #expect(body["project_id"] == .null)
        #expect(body["target_chat_id"] == nil)
        #expect(body["enabled"] == nil)
        #expect(body["schedule_cron"] == .string("0 9 * * 1-5"))
        let existing = modified(validAutomationForm()) { $0.mode = .existingChat; $0.chatID = "chat" }
        let existingBody = existing.createBody()
        #expect(existingBody["target_chat_id"] == .string("chat"))
        #expect(existingBody["new_chat_model_config_id"] == nil)
        #expect(existingBody["project_id"] == nil)
    }

    @Test("Changes send only edits and whole changed targets")
    func changes() {
        let original = validAutomationForm()
        #expect(original.changes(from: original, kind: .schedule).isEmpty)
        let renamed = modified(original) { $0.name = "  New name  " }
        #expect(renamed.changes(from: original, kind: .schedule) == ["name": .string("New name")])
        let project = modified(original) { $0.projectID = "other" }
        let target = project.changes(from: original, kind: .schedule)
        #expect(Set(target.keys) == Set(["target_mode", "new_chat_model_config_id", "project_id"]))
        #expect(target["project_id"] == .string("other"))
        let mode = modified(original) { $0.mode = .existingChat; $0.chatID = "chat" }
        let modeBody = mode.changes(from: original, kind: .schedule)
        #expect(Set(modeBody.keys) == Set(["target_mode", "target_chat_id"]))
        #expect(modeBody["target_mode"] == .string("existing_chat"))
        let event = original.changes(from: modified(original) { $0.name = "Event" }, kind: .event)
        #expect(Set(event.keys) == Set(["name"]))
    }

    @Test("Unknown targets and equivalent cron values send no target edit")
    func unknownAndCronChanges() {
        let original = modified(validAutomationForm()) {
            $0.isTargetKnown = false
            $0.modelID = nil
            $0.projectID = nil
        }
        let changed = modified(original) {
            $0.name = "New"
            $0.prompt = "Changed"
            $0.schedule = AutomationScheduleEntry(cron: "0 10 * * 1-5")
            $0.timeZone = "Europe/London"
        }
        let body = changed.changes(from: original, kind: .schedule)
        #expect(Set(body.keys) == Set(["name", "prompt", "schedule_cron", "schedule_time_zone"]))
        #expect(original.createBody()["target_mode"] == nil)
        let zero = modified(validAutomationForm()) { $0.schedule = AutomationScheduleEntry(cron: "09 09 * * 1-5") }
        let plain = modified(zero) { $0.schedule = AutomationScheduleEntry(cron: "9 9 * * 1-5") }
        #expect(plain.schedule.cron == "9 9 * * 1-5")
        #expect(plain.changes(from: zero, kind: .schedule).isEmpty)
    }

    @Test("Organization changes clear choices and titles do not affect equality")
    func organizationAndEquality() {
        let original = modified(validAutomationForm()) {
            $0.mode = .existingChat
            $0.modelID = "model"
            $0.projectID = "project"
            $0.chatID = "chat"
            $0.chatTitle = "Old title"
        }
        var same = original
        same.setOrganization("org")
        #expect(same == original)
        same.chatTitle = "New title"
        #expect(original.hasSameValues(as: same))
        same.setOrganization("other")
        #expect(same.organizationID == "other")
        #expect(same.modelID == nil && same.projectID == nil && same.chatID == nil && same.chatTitle == nil)
        #expect(same.name == original.name && same.prompt == original.prompt && same.mode == original.mode)
    }
}
