import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

@MainActor
@Suite("Automation texts")
struct AutomationTextsTests {
    private let locale = Locale(identifier: "en_US")

    private func fixture() throws -> (contract: [String: Any], now: Date, texts: AutomationTexts) {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/automations.json"))
        let contract = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let nowText = try #require(contract["now"] as? String)
        let now = try #require(Timestamp(rfc3339: nowText)).date
        let zoneID = try #require(contract["device_timezone"] as? String)
        let zone = try #require(TimeZone(identifier: zoneID))
        return (contract, now, AutomationTexts(locale: locale, deviceTimeZone: zone))
    }

    private func normalized(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private func scheduleAutomation(
        cron: String = "0 9 * * 1-5", timeZone: String = "Europe/Berlin"
    ) throws -> Automation {
        try decode(Automation.self, [
            "id": "0f000000-0000-4000-8000-000000000001",
            "organization_id": "0a000000-0000-4000-8000-000000000001",
            "owner_id": "0b000000-0000-4000-8000-000000000001",
            "name": "Schedule",
            "kind": "schedule",
            "enabled": true,
            "schedule_cron": cron,
            "schedule_time_zone": timeZone,
        ])
    }

    @Test("The shared list") func sharedList() throws {
        let (contract, now, texts) = try fixture()
        let cases = try #require(contract["list"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for (index, item) in cases.enumerated() {
            guard let expected = item["expected"] as? [String: Any] else { continue }
            let automation = try decode(Automation.self, try #require(item["response"]))
            let comment = Comment(rawValue: "case \(index)")
            if let schedule = expected["schedule"] as? [String: Any],
               let text = schedule["text"] as? String {
                #expect(normalized(texts.schedule(automation)) == normalized(text), comment)
            }
            let expectedDetail = expected["detail"] as? String
            if automation.kind == .event, let expectedDetail, expectedDetail == automation.eventName {
                #expect(normalized(texts.scheduleLine(automation)) == normalized(expectedDetail), comment)
                #expect(texts.detail(automation, now: now) == nil, comment)
            } else {
                #expect(normalized(texts.detail(automation, now: now)) == normalized(expectedDetail), comment)
            }
            #expect(
                normalized(texts.outcome(automation.lastRun)) == normalized(expected["last_run"] as? String),
                comment
            )
            #expect(
                normalized(texts.reason(automation.lastRun)) == normalized(expected["reason"] as? String),
                comment
            )
            if let expectedAt = expected["last_run_at"] as? String {
                let at = try #require(automation.lastRun?.at)
                #expect(
                    normalized(texts.date(at, of: automation, now: now)) == normalized(expectedAt), comment
                )
            }
        }
    }

    @Test("The shared schedules") func sharedSchedules() throws {
        let (contract, _, texts) = try fixture()
        let schedules = try #require(contract["schedules"] as? [[String: Any]])
        #expect(!schedules.isEmpty)
        for (index, item) in schedules.enumerated() {
            let cron = try #require(item["cron"] as? String)
            let automation = try scheduleAutomation(cron: cron)
            let actual = texts.schedule(automation)
            let comment = Comment(rawValue: "schedule \(index)")
            if let expected = item["text"] as? String {
                #expect(normalized(actual) == normalized(expected), comment)
            } else if cron.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                #expect(normalized(actual) == "Schedule unavailable", comment)
            } else {
                #expect(actual == cron, comment)
            }
        }
    }

    @Test("Every shared reason has its text") func everySharedReasonHasItsText() throws {
        let (contract, _, texts) = try fixture()
        let reasons = try #require(contract["reasons"] as? [String: String])
        #expect(!reasons.isEmpty)
        for (reason, expected) in reasons {
            let run = try decode(AutomationRun.self, ["outcome": "skipped", "reason": reason])
            #expect(normalized(texts.reason(run)) == normalized(expected), Comment(rawValue: reason))
        }
    }

    @Test("A date in another year has its year, and an unknown zone has no date")
    func dateYearAndUnknownZone() throws {
        let (_, now, texts) = try fixture()
        let automation = try scheduleAutomation(timeZone: "Europe/Berlin")
        let otherYear = try #require(Timestamp(rfc3339: "2027-01-02T08:00:00Z"))
        #expect(
            normalized(texts.date(otherYear, of: automation, now: now)) == "Jan 2, 2027, 9:00 AM"
        )
        let unknown = try scheduleAutomation(timeZone: "Nowhere/None")
        #expect(texts.date(otherYear, of: unknown, now: now) == "Date unavailable")
        let monday = try #require(Timestamp(rfc3339: "2026-12-28T08:00:00Z"))
        #expect(normalized(texts.date(monday, of: automation, now: now, weekday: true))?.hasPrefix("Monday") == true)
    }
}

@Suite("The row of an automation")
struct AutomationRowTests {
    private func automation(enabled: Bool = true, outcome: String? = nil, zone: String = "Europe/Berlin", ended: Bool = false) throws -> Automation {
        var object: [String: Any] = [
            "id": "0f000000-0000-4000-8000-000000000001", "organization_id": "0a000000-0000-4000-8000-000000000001",
            "owner_id": "0b000000-0000-4000-8000-000000000001", "name": "Schedule", "kind": "schedule", "enabled": enabled,
            "schedule_cron": "0 9 * * 1-5", "schedule_time_zone": zone,
        ]
        if let outcome { object["last_run"] = ["outcome": outcome, "at": "2026-06-15T09:00:00Z"] }
        if ended {
            object["kind"] = "mcp_event"
            object["event"] = ["event_name": "issue.created", "state": "terminated"]
        }
        return try decode(Automation.self, object)
    }

    @Test("The symbol: work, a pause, then the last run")
    func marks() throws {
        #expect(AutomationMark(try automation(enabled: false, outcome: "refused"), isRunning: true) == .working)
        #expect(AutomationMark(try automation(enabled: false), isRunning: false) == .paused)
        #expect(AutomationMark(try automation(), isRunning: false) == .waits)
        #expect(AutomationMark(try automation(outcome: "refused", ended: true), isRunning: false) == .ended)
        #expect(AutomationMark(try automation(enabled: false, ended: true), isRunning: false) == .paused)
        #expect(AutomationMark(try automation(outcome: "skipped"), isRunning: false) == .waits)
        #expect(AutomationMark(try automation(outcome: "refused"), isRunning: false) == .failed)
        #expect(AutomationMark(try automation(outcome: "accepted"), isRunning: false) == .accepted)
    }

    @Test("The time zone shows only when it is not the device's")
    func ownZone() throws {
        let texts = AutomationTexts(locale: Locale(identifier: "en_US"), deviceTimeZone: try #require(TimeZone(identifier: "Europe/Berlin")))
        #expect(!texts.scheduleLine(try automation(), hidesOwnZone: true).contains("Berlin"))
        #expect(texts.scheduleLine(try automation()).contains("Europe/Berlin"))
        #expect(texts.scheduleLine(try automation(zone: "UTC"), hidesOwnZone: true).contains("UTC"))
    }
}
