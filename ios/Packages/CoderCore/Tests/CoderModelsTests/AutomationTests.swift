import CoderModels
import CoderTestSupport
import Foundation
import Testing

private struct AutomationContract: Decodable {
    struct Case: Decodable {
        let response: JSONValue
        let expected: Expected?
    }

    struct Expected: Decodable {
        let id: String
        let kind: String
        let schedule: Schedule?
        let detail: String?
        let lastRun: String?
        let enabled: Bool

        enum CodingKeys: String, CodingKey {
            case id, kind, schedule, detail, enabled
            case lastRun = "last_run"
        }
    }

    struct Schedule: Decodable {
        let timeZone: String?

        enum CodingKeys: String, CodingKey { case timeZone = "time_zone" }
    }

    let list: [Case]
}

@Suite("Automation decoding")
struct AutomationTests {
    private func loadContract() throws -> AutomationContract {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/automations.json"))
        return try JSONDecoder().decode(AutomationContract.self, from: data)
    }

    @Test("The shared list")
    func sharedList() throws {
        let fixture = try loadContract()
        let responses = try fixture.list.map {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode($0.response))
        }
        let data = try JSONSerialization.data(withJSONObject: responses)
        let decoded = try JSONDecoder().decode(AutomationList.self, from: data)
        let cases = fixture.list.filter { $0.expected != nil }
        let expectedIDs = cases.compactMap { $0.expected?.id }
        #expect(decoded.automations.map(\.id) == expectedIDs)

        for (automation, testCase) in zip(decoded.automations, cases) {
            let expected = try #require(testCase.expected)
            let comment = Comment(rawValue: expected.id)
            if expected.kind == "unknown" {
                let rawKind = try #require(testCase.response["kind"]?.stringValue)
                #expect(automation.kind == .unknown(rawKind), comment)
                #expect(automation.kind.rawValue == rawKind, comment)
            } else {
                #expect(automation.kind.rawValue == expected.kind, comment)
            }
            #expect(automation.isEnabled == expected.enabled, comment)
            if let schedule = expected.schedule {
                #expect(automation.timeZone == schedule.timeZone, comment)
            }

            switch expected.detail {
            case "Paused":
                #expect(automation.detail == .paused, comment)
            case "Gets no more events":
                #expect(automation.detail == .ended, comment)
            case let text? where text.hasPrefix("Next run"):
                let nextRun = try #require(automation.nextRun)
                #expect(automation.detail == .nextRun(nextRun), comment)
            case let text? where text.hasPrefix("First run"):
                let firstRun = try #require(automation.nextRun)
                #expect(automation.detail == .firstRun(firstRun), comment)
            case let eventName?:
                #expect(automation.eventName == eventName, comment)
                #expect(automation.detail == nil, comment)
            case nil:
                #expect(automation.detail == nil, comment)
            }

            switch expected.lastRun {
            case "No runs yet":
                #expect(automation.lastRun == nil, comment)
            case "Accepted":
                #expect(automation.lastRun?.outcome == .accepted, comment)
            case "Skipped":
                #expect(automation.lastRun?.outcome == .skipped, comment)
            case "Failed":
                #expect(automation.lastRun?.outcome == .refused, comment)
            case let text?:
                let actual = automation.lastRun?.outcome.rawValue.replacingOccurrences(of: "_", with: " ")
                #expect(actual == text, comment)
            case nil:
                #expect(automation.lastRun == nil, comment)
            }
        }
    }

    @Test("Fields of a wrong type count as empty")
    func wrongTypes() throws {
        var object = validAutomationIDs()
        let timestamp = "2026-12-28T08:00:00Z"
        object["name"] = 5
        object["enabled"] = "yes"
        object["last_run"] = [] as [Any]
        object["next_run_times"] = [timestamp, 7, "x"] as [Any]
        object["owner"] = 1
        let automation = try decodeAutomation(object)
        #expect(automation.name == "")
        #expect(!automation.isEnabled)
        #expect(automation.lastRun == nil)
        #expect(automation.nextRuns.count == 1)
        #expect(automation.nextRuns[0].rawValue == timestamp)
        #expect(automation.ownerName == nil)
    }

    @Test("An ID that is not a UUID leaves the row out")
    func invalidIDs() throws {
        for key in ["id", "organization_id", "owner_id"] {
            var object = validAutomationIDs()
            object[key] = "../x"
            let data = try JSONSerialization.data(withJSONObject: [object])
            let list = try JSONDecoder().decode(AutomationList.self, from: data)
            #expect(list.automations.isEmpty, Comment(rawValue: key))
        }
    }

    @Test("A chat that the server did not send is not readable")
    func unreadableChat() throws {
        let chatID = "0c000000-0000-4000-8000-000000000001"
        var object = validAutomationIDs()
        object["target_mode"] = "existing_chat"
        object["target_chat_id"] = chatID
        object["target_chat"] = NSNull()
        let unreadable = try decodeAutomation(object)
        #expect(unreadable.target == .existingChat(
            id: chatID, title: "", isArchived: false, isReadable: false
        ))

        object["target_chat"] = ["title": "Release notes", "archived": true]
        let readable = try decodeAutomation(object)
        #expect(readable.target == .existingChat(
            id: chatID, title: "Release notes", isArchived: true, isReadable: true
        ))
    }
}

private func validAutomationIDs() -> [String: Any] {
    [
        "id": "0f000000-0000-4000-8000-000000000001",
        "organization_id": "0a000000-0000-4000-8000-000000000001",
        "owner_id": "0b000000-0000-4000-8000-000000000001",
    ]
}

private func decodeAutomation(_ object: [String: Any]) throws -> Automation {
    let data = try JSONSerialization.data(withJSONObject: object)
    return try JSONDecoder().decode(Automation.self, from: data)
}
