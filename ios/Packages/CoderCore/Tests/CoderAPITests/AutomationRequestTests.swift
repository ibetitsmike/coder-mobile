import CoderTestSupport
import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Automation requests and access")
struct AutomationRequestTests {
    let organizationID = "o1"
    let automationID = "a1"
    let base = "https://coder.example.com"
    let automationPath = "/api/experimental/organizations/o1/chats/automations"

    @Test("The list sends only the filters that are set")
    func listFilters() {
        expectGolden(
            API.getAutomations(organizationID: organizationID, filter: .init()),
            method: "GET",
            url: "\(base)\(automationPath)"
        )
        expectGolden(
            API.getAutomations(
                organizationID: organizationID,
                filter: .init(search: " nightly build ", isEnabled: true, isMine: true)
            ),
            method: "GET",
            url: "\(base)\(automationPath)?owner=me&enabled=true&q=nightly+build"
        )
        expectGolden(
            API.getAutomations(organizationID: organizationID, filter: .init(isEnabled: false)),
            method: "GET",
            url: "\(base)\(automationPath)?enabled=false"
        )
    }

    @Test("One automation: read, pause, run and delete")
    func oneAutomation() {
        expectGolden(
            API.getAutomation(organizationID: organizationID, id: automationID),
            method: "GET",
            url: "\(base)\(automationPath)/\(automationID)"
        )
        expectGolden(
            API.setAutomationEnabled(organizationID: organizationID, id: automationID, isEnabled: true),
            method: "PATCH",
            url: "\(base)\(automationPath)/\(automationID)",
            body: #"{"enabled":true}"#
        )
        expectGolden(
            API.setAutomationEnabled(organizationID: organizationID, id: automationID, isEnabled: false),
            method: "PATCH",
            url: "\(base)\(automationPath)/\(automationID)",
            body: #"{"enabled":false}"#
        )
        expectGolden(
            API.runAutomation(organizationID: organizationID, id: automationID),
            method: "POST",
            url: "\(base)\(automationPath)/\(automationID)/runs"
        )
        expectGolden(
            API.deleteAutomation(organizationID: organizationID, id: automationID),
            method: "DELETE",
            url: "\(base)\(automationPath)/\(automationID)"
        )
    }

    @Test("The shared permission checks")
    func sharedPermissions() throws {
        let fixture = try loadAutomationAccessContract()
        let permissions = fixture.permissions
        let rows = [
            """
            {"id":"0f000000-0000-4000-8000-000000000001","organization_id":"\(permissions.organizationID)","owner_id":"\(permissions.ownerID)","kind":"schedule","enabled":true}
            """,
            """
            {"id":"0f000000-0000-4000-8000-000000000002","organization_id":"\(permissions.organizationID)","owner_id":"\(permissions.ownerID)","kind":"schedule","enabled":false}
            """,
        ]
        let automations = try rows.map {
            try JSONDecoder().decode(Automation.self, from: Data($0.utf8))
        }
        let request = AuthorizationRequest.automationPermissions(automations)
        let actual = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(request))
        let expected = JSONValue.object(["checks": permissions.checks])
        #expect(actual == expected)
    }

    @Test("The shared cases of who may do what")
    func sharedActions() throws {
        let fixture = try loadAutomationAccessContract()
        let userID = "0b000000-0000-4000-8000-000000000001"
        let otherOwnerID = "0b000000-0000-4000-8000-000000000002"
        let organizationID = "0a000000-0000-4000-8000-000000000001"
        for testCase in fixture.actions {
            let comment = Comment(rawValue: testCase.name)
            let ownerID = testCase.mine ? userID : otherOwnerID
            let row = """
            {"id":"0f000000-0000-4000-8000-000000000001","organization_id":"\(organizationID)","owner_id":"\(ownerID)","name":"\(testCase.name)","kind":"\(testCase.kind)","enabled":\(testCase.enabled)}
            """
            let automation = try JSONDecoder().decode(Automation.self, from: Data(row.utf8))
            let access: AutomationAccess? = testCase.allowed.map { allowed in
                let prefix = "\(ownerID):\(organizationID)"
                let response: AuthorizationResponse = [
                    "\(prefix):run": allowed.run,
                    "\(prefix):update": allowed.update,
                    "\(prefix):delete": allowed.delete,
                ]
                return AutomationAccess(response, ownerID: ownerID, organizationID: organizationID)
            }
            let actions = AutomationActions(automation: automation, access: access, userID: userID)
            let expectedRun: AutomationRunBlock?
            switch testCase.run {
            case nil:
                expectedRun = nil
            case "paused":
                expectedRun = .paused
            case "not_owner":
                expectedRun = .notOwner
            case "event":
                expectedRun = .event
            case "unknown":
                expectedRun = .unknown
            default:
                #expect(Bool(false), comment)
                expectedRun = nil
            }
            #expect(actions.runBlock == expectedRun, comment)
            #expect(actions.canToggle == testCase.toggle, comment)
            #expect(actions.canEdit == testCase.edit, comment)
            #expect(actions.canDelete == testCase.delete, comment)
        }
    }

    @Test("Create and edit automation requests")
    func createAndEdit() {
        let body: [String: JSONValue] = ["name": .string("New"), "project_id": .null]
        expectGolden(
            API.createAutomation(organizationID: organizationID, body: body),
            method: "POST",
            url: "\(base)\(automationPath)",
            body: #"{"name":"New","project_id":null}"#
        )
        expectGolden(
            API.editAutomation(organizationID: organizationID, id: automationID, body: ["name": .string("New")]),
            method: "PATCH",
            url: "\(base)\(automationPath)/\(automationID)",
            body: #"{"name":"New"}"#
        )
    }

    @Test("Create automation permission checks")
    func createPermissions() throws {
        let request = AuthorizationRequest.createAutomations(
            organizationIDs: ["o1", "o2", "o1"],
            userID: "u1"
        )
        #expect(request.checks.count == 2)
        for organization in ["o1", "o2"] {
            let check = try #require(request.checks["u1:\(organization):create"])
            #expect(check.action == .create)
            #expect(check.object == AuthorizationObject(
                resourceType: .chatAutomation,
                ownerID: "u1",
                organizationID: organization
            ))
        }
    }
}

private struct AutomationAccessContract: Decodable {
    let permissions: Permissions
    let actions: [Action]

    struct Permissions: Decodable {
        let ownerID: String
        let organizationID: String
        let checks: JSONValue

        enum CodingKeys: String, CodingKey {
            case ownerID = "owner_id"
            case organizationID = "organization_id"
            case checks
        }
    }

    struct Action: Decodable {
        let name: String
        let kind: String
        let enabled: Bool
        let mine: Bool
        let allowed: Allowed?
        let run: String?
        let toggle: Bool
        let edit: Bool
        let delete: Bool
    }

    struct Allowed: Decodable {
        let run: Bool
        let update: Bool
        let delete: Bool
    }
}

private func loadAutomationAccessContract() throws -> AutomationAccessContract {
    let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/automations.json"))
    return try JSONDecoder().decode(AutomationAccessContract.self, from: data)
}
