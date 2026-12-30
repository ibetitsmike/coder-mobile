import CoderTestSupport
import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Automation client filters")
struct AutomationFilterTests {
    @Test("Search matches every field without regard to case") func searchFields() throws {
        let row = try filterAutomation(
            name: "Deploy Check",
            prompt: "Run Nightly Build",
            ownerName: "Lena Meyer",
            ownerUsername: "Lena_Dev",
            kind: "mcp_event",
            eventName: "Issue.Created"
        )
        let searches = [
            "deploy", "DEPLOY",
            "nightly", "NIGHTLY",
            "lena meyer", "LENA MEYER",
            "lena_dev", "LENA_DEV",
            "mcp event", "MCP EVENT",
            "issue.created", "ISSUE.CREATED",
        ]

        for search in searches {
            #expect(AutomationFilter(search: search).matches(row), Comment(rawValue: search))
        }
        #expect(AutomationFilter(search: " \n  DePlOy \t ").matches(row))
        #expect(AutomationFilter(search: " \n\t ").matches(row))
        #expect(!AutomationFilter(search: "missing").matches(row))
    }

    @Test("Missing searchable fields keep a row visible") func missingFields() throws {
        let noUsername = try filterAutomation(ownerUsername: nil)
        #expect(AutomationFilter(search: "absent").matches(noUsername))

        let noEventName = try filterAutomation(ownerUsername: "lena", kind: "mcp_event", eventName: nil)
        #expect(AutomationFilter(search: "absent").matches(noEventName))
    }

    @Test("Enabled and paused filters apply before search") func enabledFilters() throws {
        let enabled = try filterAutomation(name: "Deploy check", isEnabled: true)
        let paused = try filterAutomation(name: "Deploy backup", isEnabled: false)

        #expect(AutomationFilter(isEnabled: true).matches(enabled))
        #expect(!AutomationFilter(isEnabled: true).matches(paused))
        #expect(AutomationFilter(isEnabled: false).matches(paused))
        #expect(!AutomationFilter(isEnabled: false).matches(enabled))

        let enabledSearch = AutomationFilter(search: "dep", isEnabled: true)
        #expect(enabledSearch.matches(enabled))
        #expect(!enabledSearch.matches(paused))

        let pausedSearch = AutomationFilter(search: "backup", isEnabled: false)
        #expect(pausedSearch.matches(paused))
        #expect(!pausedSearch.matches(enabled))
    }

    @Test("Owner username is nil when empty") func ownerUsernameDecoding() throws {
        let row = try filterAutomation(ownerName: "Lena Meyer", ownerUsername: "Lena_Dev")
        #expect(row.ownerUsername == "Lena_Dev")
        #expect(row.ownerName == "Lena Meyer")

        let empty = try filterAutomation(ownerName: "Lena Meyer", ownerUsername: "")
        #expect(empty.ownerUsername == nil)
        #expect(empty.ownerName == "Lena Meyer")

        let fallback = try filterAutomation(ownerName: "", ownerUsername: "lena")
        #expect(fallback.ownerName == "lena")
        #expect(fallback.ownerUsername == "lena")
    }
}

private func filterAutomation(
    name: String = "Deploy check",
    prompt: String = "Run checks",
    ownerName: String? = "Lena Meyer",
    ownerUsername: String? = "Lena_Dev",
    kind: String = "schedule",
    eventName: String? = nil,
    isEnabled: Bool = true
) throws -> Automation {
    var object: [String: Any] = [
        "id": "0f000000-0000-4000-8000-000000000001",
        "organization_id": "0a000000-0000-4000-8000-000000000001",
        "owner_id": "0b000000-0000-4000-8000-000000000001",
        "name": name,
        "prompt": prompt,
        "kind": kind,
        "enabled": isEnabled,
    ]
    var owner: [String: Any] = [:]
    if let ownerName { owner["name"] = ownerName }
    if let ownerUsername { owner["username"] = ownerUsername }
    if !owner.isEmpty { object["owner"] = owner }
    if kind == "mcp_event" {
        var event: [String: Any] = [:]
        if let eventName { event["event_name"] = eventName }
        object["event"] = event
    }
    let data = try JSONSerialization.data(withJSONObject: object)
    return try JSONDecoder().decode(Automation.self, from: data)
}
