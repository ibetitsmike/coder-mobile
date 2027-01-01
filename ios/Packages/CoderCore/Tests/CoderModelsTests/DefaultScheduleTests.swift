import CoderModels
import CoderTestSupport
import Foundation
import Testing

private struct AccountScheduleContract: Decodable {
    struct ExpectedAutostart: Decodable {
        let on: Bool
        let days: [String]
        let time: String
        let timezone: String
    }

    struct ExpectedAutostop: Decodable {
        let on: Bool
        let hours: String
    }

    struct ExpectedForm: Decodable {
        let autostart: ExpectedAutostart
        let autostop: ExpectedAutostop
        let applyToExisting: Bool
        let excludedWorkspaceIDs: [String]

        enum CodingKeys: String, CodingKey {
            case autostart, autostop
            case applyToExisting = "apply_to_existing_workspaces"
            case excludedWorkspaceIDs = "excluded_workspace_ids"
        }
    }

    struct ScheduleCase: Decodable {
        let name: String
        let response: [String: JSONValue]
        let form: ExpectedForm
    }

    struct AutostartEdit: Decodable {
        let on: Bool?
        let days: [String]?
        let time: String?
        let timezone: String?
    }

    struct AutostopEdit: Decodable {
        let on: Bool?
        let hours: String?
    }

    struct Edit: Decodable {
        let autostart: AutostartEdit?
        let autostop: AutostopEdit?
        let applyToExisting: Bool?
        let excludedWorkspaceIDs: [String]?

        enum CodingKeys: String, CodingKey {
            case autostart, autostop
            case applyToExisting = "apply_to_existing_workspaces"
            case excludedWorkspaceIDs = "excluded_workspace_ids"
        }
    }

    struct EditCase: Decodable {
        let name: String
        let response: [String: JSONValue]
        let edit: Edit
        let request: [String: JSONValue]?
    }

    struct DayCase: Decodable {
        let days: [String]
        let runs: [[String]]
    }

    struct StopAfterCase: Decodable {
        let current: String
        let options: [String]
    }

    let deviceTimezone: String
    let schedules: [ScheduleCase]
    let edits: [EditCase]
    let days: [DayCase]
    let stopAfter: [StopAfterCase]

    enum CodingKeys: String, CodingKey {
        case schedules, edits, days
        case deviceTimezone = "device_timezone"
        case stopAfter = "stop_after"
    }
}

@Suite("Account default workspace schedule")
struct DefaultScheduleTests {
    private func loadContract() throws -> AccountScheduleContract {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/account-schedule.json"))
        return try JSONDecoder().decode(AccountScheduleContract.self, from: data)
    }

    private func weekdays(_ values: [String]) throws -> [Weekday] {
        try values.map { try #require(Weekday(rawValue: $0)) }
    }

    private func clockTime(_ value: String) -> ClockTime {
        ClockTime(hour: Int(value.prefix(2))!, minute: Int(value.suffix(2))!)
    }

    @Test("schedulesFollowTheContract")
    func schedulesFollowTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.schedules.isEmpty)
        for testCase in fixture.schedules {
            let saved = try SavedDefaultSchedule(body: testCase.response, timeZone: fixture.deviceTimezone)
            let expected = testCase.form
            let form = DefaultSchedule(
                autostart: AutostartForm(
                    isOn: expected.autostart.on,
                    days: Set(try weekdays(expected.autostart.days)),
                    time: clockTime(expected.autostart.time),
                    timeZone: expected.autostart.timezone
                ),
                autostop: AutostopForm(isOn: expected.autostop.on, hours: expected.autostop.hours),
                appliesToExisting: expected.applyToExisting,
                excludedWorkspaceIDs: expected.excludedWorkspaceIDs
            )
            #expect(saved.form == form, Comment(rawValue: testCase.name))
        }
    }

    @Test("editsFollowTheContract")
    func editsFollowTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.edits.isEmpty)
        for testCase in fixture.edits {
            let saved = try SavedDefaultSchedule(body: testCase.response, timeZone: fixture.deviceTimezone)
            var next = saved.form
            if let edit = testCase.edit.autostart {
                next.autostart.isOn = edit.on ?? true
                if let days = edit.days { next.autostart.days = Set(try weekdays(days)) }
                if let time = edit.time { next.autostart.time = clockTime(time) }
                if let timezone = edit.timezone { next.autostart.timeZone = timezone }
            }
            if let edit = testCase.edit.autostop {
                next.autostop.isOn = edit.on ?? true
                if let hours = edit.hours { next.autostop.hours = hours }
            }
            if let apply = testCase.edit.applyToExisting { next.appliesToExisting = apply }
            if let excluded = testCase.edit.excludedWorkspaceIDs { next.excludedWorkspaceIDs = excluded }
            if testCase.name == "no day is not saved" {
                #expect(next.autostart.problem == .days, Comment(rawValue: testCase.name))
                continue
            }
            guard let request = testCase.request else { continue }
            #expect(saved.request(for: next) == request, Comment(rawValue: testCase.name))
        }
    }

    @Test("dayRunsFollowTheContract")
    func dayRunsFollowTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.days.isEmpty)
        for testCase in fixture.days {
            let expected = try testCase.runs.map { try weekdays($0) }
            #expect(Weekday.runs(Set(try weekdays(testCase.days))) == expected, Comment(rawValue: testCase.days.joined(separator: ",")))
        }
    }

    @Test("stopAfterFollowsTheContract")
    func stopAfterFollowsTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.stopAfter.isEmpty)
        for testCase in fixture.stopAfter {
            #expect(AutostopForm.stopAfterOptions(current: testCase.current) == testCase.options, Comment(rawValue: testCase.current))
        }
    }

    @Test("anUnchangedFormSendsTheSameBody")
    func anUnchangedFormSendsTheSameBody() throws {
        let fixture = try loadContract()
        #expect(!fixture.schedules.isEmpty)
        for testCase in fixture.schedules {
            let saved = try SavedDefaultSchedule(body: testCase.response, timeZone: fixture.deviceTimezone)
            #expect(saved.request(for: saved.form) == testCase.response, Comment(rawValue: testCase.name))
        }
    }
}
