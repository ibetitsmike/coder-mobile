import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let actionOrganizationID = "0a000000-0000-4000-8000-000000000001"
private let actionOwnerID = "0b000000-0000-4000-8000-000000000001"
private let actionAutomationIDA = "0f000000-0000-4000-8000-000000000001"
private let actionAutomationIDB = "0f000000-0000-4000-8000-000000000002"

private func actionDecode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func actionError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private func actionAutomation(
    id: String = actionAutomationIDA,
    name: String = "Automation",
    isEnabled: Bool = true
) throws -> Automation {
    try actionDecode(Automation.self, [
        "id": id,
        "organization_id": actionOrganizationID,
        "owner_id": actionOwnerID,
        "name": name,
        "kind": "schedule",
        "enabled": isEnabled,
    ])
}

private func actionOrganization() throws -> Organization {
    try actionDecode(Organization.self, [
        "id": actionOrganizationID,
        "name": "Organization",
        "display_name": "",
        "icon": "",
        "description": "",
        "created_at": "2026-01-01T00:00:00Z",
        "updated_at": "2026-01-01T00:00:00Z",
        "is_default": true,
        "default_org_member_roles": [String](),
    ])
}

private actor ActionServiceFake {
    private var automationResult: Result<Automation, APIError>?
    private var listResult: Result<[Automation], APIError>?
    private var organizationsResult: Result<[Organization], APIError> = .success([])
    private var authorizeResult: Result<AuthorizationResponse, APIError> = .success([:])
    private var holdsAutomation = false
    private var holdsLists = false
    private var heldAutomations: [CheckedContinuation<Automation, APIError>] = []
    private var heldLists: [CheckedContinuation<[Automation], APIError>] = []

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { try await self.organizations() },
            list: { id, filter in try await self.list(id, filter) },
            authorize: { _ in try await self.authorize() },
            automation: { ref in try await self.automation(ref) },
            setEnabled: { _, _ in throw URLError(.badServerResponse) },
            run: { _ in throw URLError(.badServerResponse) },
            delete: { _ in throw URLError(.badServerResponse) },
            create: { _, _ in throw URLError(.badServerResponse) },
            edit: { _, _ in throw URLError(.badServerResponse) },
            modelName: { _, _ in throw URLError(.badServerResponse) },
            projectName: { _ in throw URLError(.badServerResponse) },
            canCreate: { _ in [] },
            models: { _ in [] },
            projects: { [] },
            chats: { _, _ in [] }
        )
    }

    func setAutomation(_ result: Result<Automation, APIError>) {
        automationResult = result
    }

    func setList(_ result: Result<[Automation], APIError>) {
        listResult = result
    }

    func setOrganizations(_ result: Result<[Organization], APIError>) {
        organizationsResult = result
    }

    func holdAutomation() {
        holdsAutomation = true
    }

    func holdLists() {
        holdsLists = true
    }

    var heldAutomationCount: Int {
        heldAutomations.count
    }

    var heldListCount: Int {
        heldLists.count
    }

    func releaseAutomation(_ result: Result<Automation, APIError>, at index: Int = 0) {
        guard heldAutomations.indices.contains(index) else { return }
        let continuation = heldAutomations.remove(at: index)
        switch result {
        case .success(let row):
            continuation.resume(returning: row)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func releaseList(_ result: Result<[Automation], APIError>) {
        guard !heldLists.isEmpty else { return }
        let continuation = heldLists.removeFirst()
        switch result {
        case .success(let rows):
            continuation.resume(returning: rows)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func automation(_: AutomationRef) async throws -> Automation {
        if holdsAutomation {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Automation, APIError>) in
                heldAutomations.append(continuation)
            }
        }
        guard let automationResult else { throw URLError(.badServerResponse) }
        return try automationResult.get()
    }

    func list(_: String, _: AutomationFilter) async throws -> [Automation] {
        if holdsLists {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<[Automation], APIError>) in
                heldLists.append(continuation)
            }
        }
        guard let listResult else { throw URLError(.badServerResponse) }
        return try listResult.get()
    }

    func organizations() async throws -> [Organization] {
        try organizationsResult.get()
    }

    func authorize() async throws -> AuthorizationResponse {
        try authorizeResult.get()
    }
}

private struct ActionWaitTimeout: Error {}

@MainActor
private func waitForAction(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw ActionWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
private func makeActionFeed(_ fake: ActionServiceFake) async -> AutomationFeed {
    AutomationFeed(service: await fake.service())
}

@MainActor
private func makeActionPage(_ fake: ActionServiceFake, known: Automation? = nil) async -> AutomationPageModel {
    let ref = AutomationRef(organizationID: actionOrganizationID, id: actionAutomationIDA)
    return AutomationPageModel(ref: ref, known: known, service: await fake.service())
}

@MainActor
@Suite("Automation actions")
struct AutomationActionsTests {
    @Test("find returns a direct row") func findRow() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setAutomation(.success(row))
        let service = await fake.service()

        #expect(try await service.find(row.ref) == .row(row))
    }

    @Test("find returns a listed row after 404") func findListedRow() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setAutomation(.failure(actionError(404)))
        await fake.setList(.success([row]))
        let service = await fake.service()

        #expect(try await service.find(row.ref) == .row(row))
    }

    @Test("find reports deleted when the list has no row") func findDeleted() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setAutomation(.failure(actionError(404)))
        await fake.setList(.success([]))
        let service = await fake.service()

        #expect(try await service.find(row.ref) == .deleted)
    }

    @Test("find reports unavailable when the list is 404") func findUnavailable() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setAutomation(.failure(actionError(404)))
        await fake.setList(.failure(actionError(404)))
        let service = await fake.service()

        #expect(try await service.find(row.ref) == .unavailable)
    }

    @Test("find throws other errors") func findError() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setAutomation(.failure(actionError(500)))
        let service = await fake.service()

        await #expect(throws: APIError.self) {
            try await service.find(row.ref)
        }
    }

    @Test("replace keeps row order") func replaceOrder() async throws {
        let first = try actionAutomation(id: actionAutomationIDA, name: "First")
        let second = try actionAutomation(id: actionAutomationIDB, name: "Second")
        let replacement = try actionAutomation(id: actionAutomationIDB, name: "Updated")
        let fake = ActionServiceFake()
        await fake.setOrganizations(.success([try actionOrganization()]))
        await fake.setList(.success([first, second]))
        let feed = await makeActionFeed(fake)
        await feed.refresh()

        feed.replace(replacement)

        #expect(feed.rows == [first, replacement])
        #expect(feed.changes[replacement.ref] == .replaced(replacement))
    }

    @Test("replace drops a row outside the enabled filter") func replaceFilter() async throws {
        let first = try actionAutomation(id: actionAutomationIDA, name: "First")
        let second = try actionAutomation(id: actionAutomationIDB, name: "Second")
        let disabled = try actionAutomation(id: actionAutomationIDB, name: "Disabled", isEnabled: false)
        let fake = ActionServiceFake()
        await fake.setOrganizations(.success([try actionOrganization()]))
        await fake.setList(.success([first, second]))
        let feed = await makeActionFeed(fake)
        feed.filter = AutomationFilter(isEnabled: true)
        await feed.refresh()

        feed.replace(disabled)

        #expect(feed.rows == [first])
    }

    @Test("remove leaves the row out") func removeRow() async throws {
        let first = try actionAutomation(id: actionAutomationIDA, name: "First")
        let second = try actionAutomation(id: actionAutomationIDB, name: "Second")
        let fake = ActionServiceFake()
        await fake.setOrganizations(.success([try actionOrganization()]))
        await fake.setList(.success([first, second]))
        let feed = await makeActionFeed(fake)
        await feed.refresh()

        feed.remove(second.ref)

        #expect(feed.rows == [first])
        #expect(feed.changes[second.ref] == .removed)
    }

    @Test("An older list read cannot restore a removed row") func removeAfterHeldList() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        await fake.setOrganizations(.success([try actionOrganization()]))
        await fake.setList(.success([row]))
        let feed = await makeActionFeed(fake)
        await feed.refresh()
        await fake.holdLists()
        let refresh = Task { await feed.refresh() }
        try await waitForAction { await fake.heldListCount == 1 }

        feed.remove(row.ref)
        await fake.releaseList(.success([row]))
        await refresh.value

        #expect(feed.rows.isEmpty)
        #expect(feed.changes[row.ref] == .removed)
    }

    @Test("An older page read cannot win over a replacement") func replaceAfterHeldPage() async throws {
        let old = try actionAutomation(name: "Old")
        let new = try actionAutomation(name: "New")
        let fake = ActionServiceFake()
        await fake.holdAutomation()
        let model = await makeActionPage(fake)
        let refresh = Task { await model.refresh() }
        try await waitForAction { await fake.heldAutomationCount == 1 }

        await model.apply(.replaced(new))
        await fake.releaseAutomation(.success(old))
        await refresh.value

        #expect(model.automation == new)
    }

    @Test("apply removed marks the page gone") func applyRemoved() async throws {
        let row = try actionAutomation()
        let fake = ActionServiceFake()
        let model = await makeActionPage(fake, known: row)

        await model.apply(.removed)

        #expect(model.isGone && !model.failed)
    }
}
