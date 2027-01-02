import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ProjectsFeature

@MainActor
@Suite("A project's automations")
struct ProjectAutomationsTests {
    private static let organizationID = "0a000000-0000-4000-8000-000000000001"
    private static let projectID = "0e000000-0000-4000-8000-000000000001"

    private func automation(_ number: Int, target: [String: Any]) throws -> Automation {
        try decodeJSON(Automation.self, [
            "id": "0f000000-0000-4000-8000-00000000000\(number)", "organization_id": Self.organizationID,
            "owner_id": "0b000000-0000-4000-8000-000000000001", "name": "Automation \(number)", "kind": "schedule", "enabled": true,
        ].merging(target) { $1 })
    }

    private func page(_ log: CallLog, automations: @escaping @Sendable () throws -> [Automation]) throws -> ProjectPageModel {
        var service = makeService(projects: [try project(Self.projectID, organizationID: Self.organizationID)])
        service.automations = { organizationID in
            log.append(organizationID)
            return try automations()
        }
        return ProjectPageModel(projectID: Self.projectID, cache: QueryCache(sleep: { _ in }), service: service, currentUserID: "user-me")
    }

    /// As the view does.
    private func open(_ model: ProjectPageModel) async {
        model.start()
        await until { model.project != nil }
        model.syncProjectQueries()
    }

    @Test("Only those that start chats in the project show")
    func belongs() async throws {
        let rows = [
            try automation(1, target: ["target_mode": "new_chat", "project_id": Self.projectID]),
            try automation(2, target: ["target_mode": "new_chat", "project_id": NSNull()]),
            try automation(3, target: ["target_mode": "new_chat", "project_id": "0e000000-0000-4000-8000-000000000002"]),
            try automation(4, target: ["target_mode": "existing_chat", "target_chat_id": "0c000000-0000-4000-8000-000000000001"]),
        ]
        let log = CallLog()
        let model = try page(log) { rows }
        model.setOffersAutomations(true)
        await open(model)
        await until { !model.automations.isEmpty }
        #expect(model.automations.map(\.name) == ["Automation 1"])
        #expect(log.calls == [Self.organizationID])

        model.setOffersAutomations(false)
        #expect(model.automations.isEmpty)
    }

    @Test("A deployment without automations is not asked until it offers them")
    func notOffered() async throws {
        let row = try automation(1, target: ["target_mode": "new_chat", "project_id": Self.projectID])
        let log = CallLog()
        let model = try page(log) { [row] }
        await open(model)
        #expect(log.calls.isEmpty)

        model.setOffersAutomations(true)
        await until { model.automations.count == 1 }
    }

    @Test("A failure shows and can be tried again")
    func retry() async throws {
        let row = try automation(1, target: ["target_mode": "new_chat", "project_id": Self.projectID])
        let log = CallLog()
        let model = try page(log) {
            if log.calls.count == 1 { throw URLError(.timedOut) }
            return [row]
        }
        model.setOffersAutomations(true)
        await open(model)
        await until { model.automationsError != nil }
        model.retryAutomations()
        await until { model.automations.count == 1 }
        #expect(model.automationsError == nil)
    }
}
