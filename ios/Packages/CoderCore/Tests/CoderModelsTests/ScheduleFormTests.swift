import CoderModels
import CoderTestSupport
import Foundation
import Testing

private struct ScheduleContract: Decodable {
    struct AutostartCase: Decodable {
        struct Form: Decodable {
            let days: [String]
            let time: String?
            let timezone: String
        }

        let name: String
        let schedule: String?
        let form: Form?
        let request: String?
    }

    struct AutostopCase: Decodable {
        let name: String
        let ttlMS: Int64?
        let hours: String?
        let request: Int64?

        enum CodingKeys: String, CodingKey {
            case name, hours, request
            case ttlMS = "ttl_ms"
        }
    }

    struct HoursCase: Decodable {
        let typed: String
        let problem: String?
    }

    let autostart: [AutostartCase]
    let autostop: [AutostopCase]
    let hours: [HoursCase]
}

@Suite("Workspace schedule forms")
struct ScheduleFormTests {
    private func loadContract() throws -> ScheduleContract {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-schedule.json"))
        return try JSONDecoder().decode(ScheduleContract.self, from: data)
    }

    @Test("autostartFollowsTheContract")
    func autostartFollowsTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.autostart.isEmpty)
        for testCase in fixture.autostart {
            let form = AutostartForm(schedule: testCase.schedule)
            #expect((testCase.form != nil) == form.isOn, Comment(rawValue: testCase.name))
            if let expected = testCase.form {
                let days = try Set(expected.days.map { try #require(Weekday(rawValue: $0)) })
                #expect(form.days == days, Comment(rawValue: testCase.name))
                let time = form.time.map { String(format: "%02d:%02d", $0.hour, $0.minute) }
                #expect(time == expected.time, Comment(rawValue: testCase.name))
                #expect(form.timeZone == expected.timezone, Comment(rawValue: testCase.name))
            }
            if let request = testCase.request {
                #expect(form.schedule == request, Comment(rawValue: testCase.name))
            } else {
                #expect(form.problem == .time, Comment(rawValue: testCase.name))
            }
        }
    }

    @Test("autostopFollowsTheContract")
    func autostopFollowsTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.autostop.isEmpty)
        for testCase in fixture.autostop {
            let form = AutostopForm(ttl: testCase.ttlMS)
            #expect(form.isOn == (testCase.hours != nil), Comment(rawValue: testCase.name))
            let expectedHours = form.isOn ? (testCase.hours ?? "") : ""
            #expect(form.hours == expectedHours, Comment(rawValue: testCase.name))
            #expect(form.ttl == testCase.request, Comment(rawValue: testCase.name))
        }
    }

    @Test("hoursFollowTheContract")
    func hoursFollowTheContract() throws {
        let fixture = try loadContract()
        #expect(!fixture.hours.isEmpty)
        for testCase in fixture.hours {
            let expected: ScheduleProblem?
            switch testCase.problem {
            case "hours": expected = .hours
            case "too_many_hours": expected = .tooManyHours
            default: expected = nil
            }
            let form = AutostopForm(isOn: true, hours: testCase.typed)
            #expect(form.problem == expected, Comment(rawValue: testCase.typed))
        }
    }

    @Test("aCommaWorksToo")
    func aCommaWorksToo() {
        #expect(AutostopForm(isOn: true, hours: "1,5").ttl == 5_400_000)
    }

    @Test("oddInput")
    func oddInput() {
        for input in ["1e99", "8h", ".", " "] {
            #expect(AutostopForm(isOn: true, hours: input).problem == .hours, Comment(rawValue: input))
        }
        #expect(AutostopForm(isOn: true, hours: "99999999999999999999").problem == .tooManyHours)
    }

    @Test("oddDays")
    func oddDays() {
        for field in ["5-2", "8", "1-x", "*/0"] {
            let form = AutostartForm(schedule: "CRON_TZ=UTC 0 9 * * \(field)")
            #expect(form.days.isEmpty, Comment(rawValue: field))
        }
        let form = AutostartForm(schedule: "CRON_TZ=UTC 0 9 * * */2")
        #expect(form.days == [.sunday, .tuesday, .thursday, .saturday])
    }

    @Test("suggestedLeavesOutBlockedDays")
    func suggestedLeavesOutBlockedDays() {
        let form = AutostartForm.suggested(days: [.monday, .friday, .saturday], timeZone: "Europe/Berlin")
        let expected = AutostartForm(
            isOn: true,
            days: [.monday, .friday],
            time: ClockTime(hour: 9, minute: 30),
            timeZone: "Europe/Berlin"
        )
        #expect(form == expected)
    }
}
