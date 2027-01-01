import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Default schedule text")
struct DefaultScheduleTextTests {
    private let locale = Locale(identifier: "en_US")

    private func contract() throws -> [String: Any] {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/account-schedule.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    @Test func summariesFollowTheContract() throws {
        let fixture = try contract()
        let cases = try #require(fixture["schedules"] as? [[String: Any]])
        let timeZone = try #require(fixture["device_timezone"] as? String)
        #expect(!cases.isEmpty)
        for item in cases {
            let response = try decodeJSON([String: JSONValue].self, try #require(item["response"]))
            let saved = try SavedDefaultSchedule(body: response, timeZone: timeZone)
            let expected = try #require(item["summary"] as? String)
            #expect(
                normalized(DefaultScheduleText.summary(saved.form, locale: locale)) == expected,
                Comment(rawValue: item["name"] as? String ?? "")
            )
        }
    }

    @Test func daysFollowTheContract() throws {
        let fixture = try contract()
        let cases = try #require(fixture["days"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let values = try #require(item["days"] as? [String])
            let days = Set(try values.map { try #require(Weekday(rawValue: $0)) })
            for (key, short) in [("long", false), ("short", true)] {
                let expected = try #require(item[key] as? String)
                #expect(
                    normalized(DefaultScheduleText.days(days, short: short, locale: locale)) == expected,
                    Comment(rawValue: "\(values), \(key)")
                )
            }
        }
    }

    @Test func severalStartsADayHaveATextOfTheirOwn() throws {
        let saved = try SavedDefaultSchedule(
            body: ["autostart_schedule": .string("CRON_TZ=UTC 0,30 9 * * 1-5")],
            timeZone: "Europe/Berlin"
        )
        #expect(
            normalized(DefaultScheduleText.summary(saved.form, locale: locale)) ==
                "Starts at several times Monday to Friday. Stops after the template default."
        )
    }

    @Test func rowLabels() throws {
        let cases: [(String?, Int64?, String)] = [
            ("CRON_TZ=UTC 30 9 * * 1-5", 28_800_000, "Starts 9:30 AM, Mon to Fri, stops after 8 hours"),
            ("CRON_TZ=UTC 30 9 * * 1-5", nil, "Starts 9:30 AM, Mon to Fri"),
            (nil, 28_800_000, "Stops after 8 hours"),
            (nil, nil, "No schedule"),
        ]
        for (schedule, ttl, expected) in cases {
            let workspace = try Fixture.workspace {
                $0.autostartSchedule = schedule
                $0.ttlMs = ttl
            }
            #expect(normalized(DefaultScheduleText.rowLabel(workspace, locale: locale)) == expected)
        }
    }
}
