import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let organizationA = "0a000000-0000-4000-8000-000000000001"
private let organizationB = "0a000000-0000-4000-8000-000000000002"
private let owner = "0b000000-0000-4000-8000-000000000001"

private typealias ListResult = Result<[Automation], APIError>
private typealias OrganizationsResult = Result<[Organization], APIError>
private typealias AuthorizationResult = Result<AuthorizationResponse, APIError>

private func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func apiError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private func organization(
    _ id: String,
    name: String,
    displayName: String = "",
    isDefault: Bool = false
) throws -> Organization {
    try decode(Organization.self, [
        "id": id,
        "name": name,
        "display_name": displayName,
        "icon": "",
        "description": "",
        "created_at": "2026-01-01T00:00:00Z",
        "updated_at": "2026-01-01T00:00:00Z",
        "is_default": isDefault,
        "default_org_member_roles": [String](),
    ])
}

private func automation(
    _ organizationID: String = organizationA,
    ownerID: String = owner,
    name: String = "Automation",
    ownerUsername: String? = nil,
    isEnabled: Bool = true
) throws -> Automation {
    var object: [String: Any] = [
        "id": UUID().uuidString,
        "organization_id": organizationID,
        "owner_id": ownerID,
        "name": name,
        "kind": "schedule",
        "enabled": isEnabled,
    ]
    if let ownerUsername { object["owner"] = ["username": ownerUsername] }
    return try decode(Automation.self, object)
}

private actor FakeAutomations {
    private var organizationsResult: OrganizationsResult = .success([])
    private var listResults: [String: [ListResult]] = [:]
    private var authorizeResult: AuthorizationResult = .success([:])
    private var holdsLists = false
    private var heldLists: [String: [CheckedContinuation<[Automation], APIError>]] = [:]
    private var listCalls: [(String, AutomationFilter)] = []
    private var authorizationRequests: [AuthorizationRequest] = []

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { try await self.organizations() },
            list: { id, filter in try await self.list(id, filter) },
            authorize: { try await self.authorize($0) },
            automation: { _ in throw URLError(.badServerResponse) },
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

    func setOrganizations(_ result: OrganizationsResult) {
        organizationsResult = result
    }

    func setList(_ result: ListResult, for id: String) {
        listResults[id] = [result]
    }

    func setAuthorize(_ result: AuthorizationResult) {
        authorizeResult = result
    }

    func holdLists() {
        holdsLists = true
    }

    var heldListCount: [String: Int] {
        heldLists.mapValues(\.count)
    }

    var recordedListCalls: [(String, AutomationFilter)] {
        listCalls
    }

    var recordedAuthorizations: [AuthorizationRequest] {
        authorizationRequests
    }

    func organizations() async throws -> [Organization] {
        return try organizationsResult.get()
    }

    func list(_ id: String, _ filter: AutomationFilter) async throws -> [Automation] {
        listCalls.append((id, filter))
        if holdsLists {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<[Automation], APIError>) in
                heldLists[id, default: []].append(continuation)
            }
        }
        var answers = listResults[id] ?? []
        let answer = answers.count > 1 ? answers.removeFirst() : answers.first ?? .success([])
        listResults[id] = answers
        return try answer.get()
    }

    func authorize(_ request: AuthorizationRequest) async throws -> AuthorizationResponse {
        authorizationRequests.append(request)
        return try authorizeResult.get()
    }

    func releaseList(_ id: String, _ result: ListResult) {
        guard var continuations = heldLists[id], !continuations.isEmpty else { return }
        let continuation = continuations.removeFirst()
        if continuations.isEmpty {
            heldLists[id] = nil
        } else {
            heldLists[id] = continuations
        }
        switch result {
        case .success(let rows):
            continuation.resume(returning: rows)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func releaseList(_ id: String, _ result: ListResult, at index: Int) {
        guard var continuations = heldLists[id], continuations.indices.contains(index) else { return }
        let continuation = continuations.remove(at: index)
        if continuations.isEmpty {
            heldLists[id] = nil
        } else {
            heldLists[id] = continuations
        }
        switch result {
        case .success(let rows):
            continuation.resume(returning: rows)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }
}

private struct WaitTimeout: Error {}

@MainActor
private func waitUntil(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw WaitTimeout() }
        await Task.yield()
    }
}

@MainActor
@Suite("Automation feed")
struct AutomationFeedTests {
    private func makeFeed(_ fake: FakeAutomations) async -> AutomationFeed {
        AutomationFeed(service: await fake.service())
    }

    @Test("The default organization comes first and server row order is kept") func order() async throws {
        let defaultOrganization = try organization(organizationA, name: "Zulu", isDefault: true)
        let otherOrganization = try organization(organizationB, name: "Ignored", displayName: "Alpha")
        let defaultSecond = try automation(name: "default second")
        let defaultFirst = try automation(name: "default first")
        let other = try automation(organizationB, name: "other")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([otherOrganization, defaultOrganization]))
        await fake.setList(.success([defaultSecond, defaultFirst]), for: organizationA)
        await fake.setList(.success([other]), for: organizationB)
        let feed = await makeFeed(fake)

        await feed.refresh()

        #expect(feed.organizations.map(\.id) == [organizationA, organizationB])
        #expect(feed.rows.map(\.name) == ["default second", "default first", "other"])
    }

    @Test("A list failure keeps same filter rows and recovers") func listFailure() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let secondOrganization = try organization(organizationB, name: "Second")
        let old = try automation(name: "old")
        let other = try automation(organizationB, name: "other")
        let replacement = try automation(name: "replacement")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization, secondOrganization]))
        await fake.setList(.success([old]), for: organizationA)
        await fake.setList(.success([other]), for: organizationB)
        let feed = await makeFeed(fake)
        await feed.refresh()

        await fake.setList(.failure(apiError(500)), for: organizationA)
        await feed.refresh()

        #expect(feed.failedOrganizations.map(\.id) == [organizationA])
        #expect(feed.rows.map(\.name) == ["old", "other"])

        await fake.setList(.success([replacement]), for: organizationA)
        await feed.refresh()

        #expect(feed.failedOrganizations.isEmpty)
        #expect(feed.rows.map(\.name) == ["replacement", "other"])
    }

    @Test("Missing lists are unavailable only when every shown list is missing") func missingLists() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let secondOrganization = try organization(organizationB, name: "Second")
        let row = try automation()
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization, secondOrganization]))
        await fake.setList(.failure(apiError(404)), for: organizationA)
        await fake.setList(.failure(apiError(404)), for: organizationB)
        let feed = await makeFeed(fake)

        await feed.refresh()

        #expect(feed.isUnavailable)
        #expect(feed.failedOrganizations.isEmpty)

        await fake.setList(.success([row]), for: organizationA)
        await feed.refresh()

        #expect(!feed.isUnavailable)
        #expect(feed.failedOrganizations.isEmpty)
        #expect(feed.rows.map(\.name) == ["Automation"])
    }

    @Test("An old search answer cannot replace a new filter") func oldSearchAnswer() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let old = try automation(name: "old")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization]))
        await fake.holdLists()
        let feed = await makeFeed(fake)
        let refresh = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 1 }

        feed.filter = AutomationFilter(search: "new")
        await fake.releaseList(organizationA, .success([old]))
        await refresh.value

        #expect(feed.rows.isEmpty)
    }

    @Test("Old rows remain visible until the first new filter answer") func oldRowsStayVisible() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let old = try automation(name: "old")
        let new = try automation(name: "new")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization]))
        await fake.setList(.success([old]), for: organizationA)
        let feed = await makeFeed(fake)
        await feed.refresh()
        await fake.holdLists()

        feed.filter = AutomationFilter(search: "new")
        let refresh = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 1 }
        #expect(feed.rows.map(\.name) == ["old"])

        await fake.releaseList(organizationA, .success([new]))
        await refresh.value

        #expect(feed.rows.map(\.name) == ["new"])
    }

    @Test("Permissions are cached and a failure is retried") func permissions() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let row = try automation()
        let successful = FakeAutomations()
        await successful.setOrganizations(.success([firstOrganization]))
        await successful.setList(.success([row]), for: organizationA)
        let feed = await makeFeed(successful)

        await feed.refresh()
        await feed.refresh()

        let requests = await successful.recordedAuthorizations
        let listCalls = await successful.recordedListCalls
        #expect(requests.count == 1)
        #expect(listCalls.count == 2)
        #expect(feed.access(for: row) != nil)

        let failing = FakeAutomations()
        await failing.setOrganizations(.success([firstOrganization]))
        await failing.setList(.success([row]), for: organizationA)
        await failing.setAuthorize(.failure(apiError(500)))
        let failedFeed = await makeFeed(failing)
        await failedFeed.refresh()

        #expect(failedFeed.accessFailed)
        #expect(failedFeed.access(for: row) == nil)

        await failedFeed.refresh()
        let failedRequests = await failing.recordedAuthorizations
        #expect(failedRequests.count == 2)
    }

    @Test("Organization failures keep an earlier list") func organizationFailure() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let row = try automation()
        let newer = try automation(name: "newer")
        let fake = FakeAutomations()
        await fake.setOrganizations(.failure(apiError(500)))
        let feed = await makeFeed(fake)

        await feed.refresh()
        #expect(feed.organizationsFailed)
        #expect(feed.organizations.isEmpty)

        await fake.setOrganizations(.success([firstOrganization]))
        await fake.setList(.success([row]), for: organizationA)
        await feed.refresh()
        #expect(!feed.organizationsFailed)
        #expect(feed.organizations.map(\.id) == [organizationA])

        await fake.setOrganizations(.failure(apiError(500)))
        await fake.setList(.success([newer]), for: organizationA)
        await feed.refresh()
        #expect(feed.organizations.map(\.id) == [organizationA])
        #expect(feed.rows.map(\.name) == ["newer"])
        #expect(!feed.organizationsFailed)
    }

    @Test("An older list answer cannot replace a newer one") func overlappingLists() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let old = try automation(name: "old")
        let new = try automation(name: "new")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization]))
        await fake.holdLists()
        let feed = await makeFeed(fake)
        let first = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 1 }
        let second = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 2 }

        await fake.releaseList(organizationA, .success([new]), at: 1)
        await second.value
        await fake.releaseList(organizationA, .success([old]), at: 0)
        await first.value

        #expect(feed.rows.map(\.name) == ["new"])
    }

    @Test("An older list failure cannot replace a newer answer") func overlappingListFailure() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let new = try automation(name: "new")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization]))
        await fake.holdLists()
        let feed = await makeFeed(fake)
        let first = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 1 }
        let second = Task { await feed.refresh() }
        try await waitUntil { await fake.heldListCount[organizationA] == 2 }

        await fake.releaseList(organizationA, .success([new]), at: 1)
        await second.value
        await fake.releaseList(organizationA, .failure(apiError(500)), at: 0)
        await first.value

        #expect(feed.rows.map(\.name) == ["new"])
        #expect(feed.failedOrganizations.isEmpty)
    }

    @Test("A missing selected organization clears the selection") func missingSelectedOrganization() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let secondOrganization = try organization(organizationB, name: "Second")
        let firstRow = try automation(name: "first")
        let secondRow = try automation(organizationB, name: "second")
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization, secondOrganization]))
        await fake.setList(.success([firstRow]), for: organizationA)
        await fake.setList(.success([secondRow]), for: organizationB)
        let feed = await makeFeed(fake)
        feed.organizationID = organizationB
        await feed.refresh()
        #expect(feed.rows.map(\.name) == ["second"])

        await fake.setOrganizations(.success([firstOrganization]))
        await feed.refresh()

        #expect(feed.organizationID == nil)
        #expect(feed.rows.map(\.name) == ["first"])
        #expect(feed.isLoaded)
    }

    @Test("Client filters apply to answers from older servers") func clientFilters() async throws {
        let firstOrganization = try organization(organizationA, name: "First")
        let deploy = try automation(name: "Deploy check", ownerUsername: "deploy", isEnabled: true)
        let backup = try automation(name: "Backup", ownerUsername: "backup", isEnabled: false)
        let fake = FakeAutomations()
        await fake.setOrganizations(.success([firstOrganization]))
        await fake.setList(.success([deploy, backup]), for: organizationA)
        let feed = await makeFeed(fake)

        feed.filter = AutomationFilter(isEnabled: true)
        await feed.refresh()
        #expect(feed.rows.map(\.name) == ["Deploy check"])

        feed.filter = AutomationFilter(isEnabled: false)
        await feed.refresh()
        #expect(feed.rows.map(\.name) == ["Backup"])

        feed.filter = AutomationFilter(search: " DEP ")
        await feed.refresh()
        #expect(feed.rows.map(\.name) == ["Deploy check"])

        feed.filter = AutomationFilter(search: "dep", isEnabled: false)
        await feed.refresh()
        #expect(feed.rows.isEmpty)

        feed.filter = AutomationFilter()
        await feed.refresh()
        #expect(feed.rows.map(\.name) == ["Deploy check", "Backup"])
    }
}
