import CoderModels
import CoderTestSupport
import Foundation
import Testing

@Suite("Automation schedules")
struct AutomationScheduleTests {
    private struct Contract: Decodable {
        struct Case: Decodable {
            let cron: String
            let text: String?
            let form: Form?
        }

        struct Form: Decodable {
            let days: [String]
            let time: String
        }

        let schedules: [Case]
    }

    private func loadContract() throws -> Contract {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/automations.json"))
        return try JSONDecoder().decode(Contract.self, from: data)
    }

    @Test("The shared expressions")
    func sharedExpressions() throws {
        let fixture = try loadContract()
        #expect(!fixture.schedules.isEmpty)
        for testCase in fixture.schedules {
            let schedule = AutomationSchedule(cron: testCase.cron)
            #expect((schedule != nil) == (testCase.text != nil), Comment(rawValue: testCase.cron))
            if let form = testCase.form {
                guard let schedule else {
                    #expect(Bool(false), Comment(rawValue: testCase.cron))
                    continue
                }
                guard case .days(let days, let time) = schedule else {
                    #expect(Bool(false), Comment(rawValue: testCase.cron))
                    continue
                }
                let expectedDays = try Set(form.days.map { try #require(Weekday(rawValue: $0)) })
                #expect(days == expectedDays, Comment(rawValue: testCase.cron))
                let actualTime = String(format: "%02d:%02d", time.hour, time.minute)
                #expect(actualTime == form.time, Comment(rawValue: testCase.cron))
            } else if let schedule {
                if case .days = schedule {
                    #expect(Bool(false), Comment(rawValue: testCase.cron))
                }
            }
        }
    }

    @Test("Expressions without a days form")
    func expressionsWithoutADaysForm() {
        #expect(AutomationSchedule(cron: "0 * * * *") == .everyHour(minute: 0))
        #expect(AutomationSchedule(cron: "15 * * * *") == .everyHour(minute: 15))
        #expect(AutomationSchedule(cron: "*/5 * * * *") == .everyMinutes(5))
        #expect(AutomationSchedule(cron: "0 9 1 * *") == .monthDay(1, ClockTime(hour: 9, minute: 0)))
        #expect(AutomationSchedule(cron: "*/0 * * * *") == nil)
        #expect(AutomationSchedule(cron: "+5 9 * * *") == nil)
        #expect(AutomationSchedule(cron: "60 9 * * *") == nil)
        #expect(AutomationSchedule(cron: "0 9 32 * *") == nil)
    }
}
