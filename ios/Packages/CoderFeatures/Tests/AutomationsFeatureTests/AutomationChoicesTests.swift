import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let choiceA = "0a000000-0000-4000-8000-000000000001"
private let choiceB = "0a000000-0000-4000-8000-000000000002"
private let choiceC = "0a000000-0000-4000-8000-000000000003"
private let choiceUser = "user"
private let choiceOld = "2026-01-01T00:00:00Z"
private let choiceNew = "2026-01-02T00:00:00Z"

private typealias ChoiceModelsResult = Result<[ModelSelectorOption], APIError>
private typealias ChoiceProjectsResult = Result<[ChatProject], APIError>
private typealias ChoiceChatsResult = Result<[Chat], APIError>

private func decodeChoice<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func choiceError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private func choiceOrganization(_ id: String, name: String, isDefault: Bool = false) throws -> Organization {
    try decodeChoice(Organization.self, [
        "id": id, "name": name, "display_name": "", "icon": "", "description": "",
        "created_at": choiceOld, "updated_at": choiceOld, "is_default": isDefault,
        "default_org_member_roles": [String](),
    ])
}

private func choiceModel(_ id: String) -> ModelSelectorOption {
    ModelSelectorOption(id: id, provider: "provider", providerID: "provider", model: id, displayName: id)
}

private func choiceProject(_ id: String, organizationID: String) throws -> ChatProject {
    try decodeChoice(ChatProject.self, [
        "id": id, "organization_id": organizationID, "owner_id": choiceUser, "name": id,
        "description": "", "icon": "", "limit_templates": false, "templates": [],
        "hidden_template_count": 0, "created_at": choiceOld, "updated_at": choiceOld,
        "permissions": ["update": true, "delete": true, "share": true],
    ])
}

private func choiceChat(
    _ id: String,
    ownerID: String = choiceUser,
    organizationID: String = choiceA,
    updatedAt: String = choiceOld,
    extra: [String: Any] = [:]
) throws -> Chat {
    var object: [String: Any] = [
        "id": id, "organization_id": organizationID, "owner_id": ownerID,
        "last_model_config_id": "", "title": id, "title_source": "generated",
        "title_updated_at": updatedAt, "status": "waiting", "created_at": updatedAt,
        "updated_at": updatedAt, "archived": false, "shared": false, "pin_order": 0,
        "mcp_server_ids": [], "labels": [:], "has_unread": false, "client_type": "ui", "children": [],
    ]
    object.merge(extra) { _, new in new }
    return try decodeChoice(Chat.self, object)
}

private func choiceFailed<Item: Sendable>(_ choice: AutomationChoice<Item>) -> Bool {
    if case .failed = choice { return true }
    return false
}

private actor FakeAutomationChoices {
    private var organizationsResult: Result<[Organization], APIError> = .success([])
    private var canCreateResult: Result<Set<String>, APIError> = .success([])
    private var modelsResults: [String: ChoiceModelsResult] = [:]
    private var projectsResult: ChoiceProjectsResult = .success([])
    private var chatsResults: [ChoiceChatsResult] = []
    private var holdsModels = false
    private var holdsChats = false
    private var heldModels: [String: [CheckedContinuation<[ModelSelectorOption], APIError>]] = [:]
    private var heldChats: [CheckedContinuation<[Chat], APIError>] = []
    private(set) var chatCalls: [(String, Int)] = []

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { try await self.organizations() },
            list: { _, _ in [] },
            authorize: { _ in [:] },
            automation: { _ in throw URLError(.badServerResponse) },
            setEnabled: { _, _ in throw URLError(.badServerResponse) },
            run: { _ in throw URLError(.badServerResponse) },
            delete: { _ in throw URLError(.badServerResponse) },
            create: { _, _ in throw URLError(.badServerResponse) },
            edit: { _, _ in throw URLError(.badServerResponse) },
            modelName: { _, _ in throw URLError(.badServerResponse) },
            projectName: { _ in throw URLError(.badServerResponse) },
            canCreate: { try await self.canCreate($0) },
            models: { try await self.models($0) },
            projects: { try await self.projects() },
            chats: { try await self.chats($0, $1) }
        )
    }

    func setOrganizations(_ result: Result<[Organization], APIError>) { organizationsResult = result }
    func setCanCreate(_ result: Result<Set<String>, APIError>) { canCreateResult = result }
    func setModels(_ result: ChoiceModelsResult, for id: String) { modelsResults[id] = result }
    func setProjects(_ result: ChoiceProjectsResult) { projectsResult = result }
    func setChatsResults(_ results: [ChoiceChatsResult]) { chatsResults = results }
    func holdModels() { holdsModels = true }
    func holdChats() { holdsChats = true }
    var heldChatCount: Int { heldChats.count }
    func heldModelCount(_ id: String) -> Int { heldModels[id]?.count ?? 0 }

    func organizations() async throws -> [Organization] { try organizationsResult.get() }
    func canCreate(_ ids: [String]) async throws -> Set<String> { try canCreateResult.get() }

    func models(_ id: String) async throws -> [ModelSelectorOption] {
        if holdsModels {
            return try await withCheckedThrowingContinuation { continuation in
                heldModels[id, default: []].append(continuation)
            }
        }
        return try (modelsResults[id] ?? .success([])).get()
    }

    func projects() async throws -> [ChatProject] { try projectsResult.get() }

    func chats(_ search: String, _ offset: Int) async throws -> [Chat] {
        chatCalls.append((search, offset))
        if holdsChats {
            return try await withCheckedThrowingContinuation { continuation in
                heldChats.append(continuation)
            }
        }
        guard !chatsResults.isEmpty else { return [] }
        return try chatsResults.removeFirst().get()
    }

    func releaseModels(_ id: String, _ result: ChoiceModelsResult) {
        guard var continuations = heldModels[id], !continuations.isEmpty else { return }
        let continuation = continuations.removeFirst()
        heldModels[id] = continuations.isEmpty ? nil : continuations
        switch result {
        case .success(let rows): continuation.resume(returning: rows)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }

    func releaseChat(_ result: ChoiceChatsResult, at index: Int = 0) {
        guard heldChats.indices.contains(index) else { return }
        let continuation = heldChats.remove(at: index)
        switch result {
        case .success(let rows): continuation.resume(returning: rows)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

private struct ChoiceWaitTimeout: Error {}

@MainActor
private func waitForChoice(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw ChoiceWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
@Suite("Automation choices")
struct AutomationChoicesTests {
    @Test func chatQuery() {
        let base = "archived:false source:created_by_me"
        #expect(AutomationsService.chatQuery("  ") == base)
        #expect(AutomationsService.chatQuery("  nightly \"build\"  ") == base + " search:\"nightly build\"")
        #expect(AutomationsService.chatQuery("\"\"") == base + " search:\" \"")
    }

    @Test func organizationsPermissionAndRetry() async throws {
        let first = try choiceOrganization(choiceA, name: "Zulu")
        let defaultOrganization = try choiceOrganization(choiceB, name: "Alpha", isDefault: true)
        let denied = try choiceOrganization(choiceC, name: "Beta")
        let fake = FakeAutomationChoices()
        await fake.setOrganizations(.failure(choiceError(500)))
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        await choices.loadOrganizations()
        #expect(choiceFailed(choices.organizations))

        await fake.setOrganizations(.success([denied, first, defaultOrganization]))
        await fake.setCanCreate(.success([choiceA, choiceB]))
        await choices.loadOrganizations()
        #expect(choices.organizations.items?.map(\.id) == [choiceB, choiceA])

        await fake.setOrganizations(.failure(choiceError(500)))
        await choices.loadOrganizations()
        #expect(choices.organizations.items?.map(\.id) == [choiceB, choiceA])
    }

    @Test func targetOrganizationAndIndependentFailure() async throws {
        let modelA = choiceModel("model-a"), modelB = choiceModel("model-b")
        let projectA = try choiceProject("project-a", organizationID: choiceA)
        let projectB = try choiceProject("project-b", organizationID: choiceB)
        let fake = FakeAutomationChoices()
        await fake.setModels(.success([modelA]), for: choiceA)
        await fake.setModels(.success([modelB]), for: choiceB)
        await fake.setProjects(.success([projectA, projectB]))
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        await choices.loadTarget(organizationID: choiceA)
        #expect(choices.models.items == [modelA])
        #expect(choices.projects.items == [projectA])

        await fake.setModels(.failure(choiceError(500)), for: choiceB)
        await choices.loadTarget(organizationID: choiceB)
        #expect(choiceFailed(choices.models))
        #expect(choices.projects.items == [projectB])
    }

    @Test func lateTargetAnswerIsDropped() async throws {
        let modelA = choiceModel("model-a"), modelB = choiceModel("model-b")
        let projectA = try choiceProject("project-a", organizationID: choiceA)
        let projectB = try choiceProject("project-b", organizationID: choiceB)
        let fake = FakeAutomationChoices()
        await fake.setProjects(.success([projectA, projectB]))
        await fake.holdModels()
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        let old = Task { await choices.loadTarget(organizationID: choiceA) }
        try await waitForChoice { await fake.heldModelCount(choiceA) == 1 }
        let new = Task { await choices.loadTarget(organizationID: choiceB) }
        try await waitForChoice { await fake.heldModelCount(choiceB) == 1 }
        await fake.releaseModels(choiceB, .success([modelB]))
        await new.value
        await fake.releaseModels(choiceA, .success([modelA]))
        await old.value

        #expect(choices.models.items == [modelB])
        #expect(choices.projects.items == [projectB])
    }

    @Test func chatsThatDoNotFitAreLeftOut() async throws {
        let oldest = try choiceChat("oldest", updatedAt: choiceOld)
        let newest = try choiceChat("newest", updatedAt: choiceNew)
        let otherOwner = try choiceChat("other-owner", ownerID: "other")
        let otherOrganization = try choiceChat("other-organization", organizationID: choiceB)
        let child = try choiceChat("child", extra: ["parent_chat_id": "parent"])
        let archived = try choiceChat("archived", extra: ["archived": true])
        let fake = FakeAutomationChoices()
        await fake.setChatsResults([.success([oldest, otherOwner, otherOrganization, child, archived, newest])])
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        await choices.loadChats(organizationID: choiceA, search: "")

        #expect(choices.chats.items?.map(\.id) == ["newest", "oldest"])
        let calls = await fake.chatCalls
        #expect(calls.map { $0.1 } == [0])
        #expect(!choices.hasMoreChats)
    }

    @Test func fullPageWithoutFitReadsOn() async throws {
        let ignored = try (0..<50).map { try choiceChat("ignored-\($0)", ownerID: "other") }
        let fitting = try choiceChat("fitting")
        let fake = FakeAutomationChoices()
        await fake.setChatsResults([.success(ignored), .success([fitting])])
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        await choices.loadChats(organizationID: choiceA, search: "")

        let calls = await fake.chatCalls
        #expect(calls.map { $0.1 } == [0, 50])
        #expect(choices.chats.items?.map(\.id) == ["fitting"])
        #expect(!choices.hasMoreChats)
    }

    @Test func chatPagesAreLimitedToFive() async throws {
        let ignored = try (0..<50).map { try choiceChat("ignored-\($0)", ownerID: "other") }
        let fake = FakeAutomationChoices()
        await fake.setChatsResults(Array(repeating: ChoiceChatsResult.success(ignored), count: 5))
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        await choices.loadChats(organizationID: choiceA, search: "")

        let calls = await fake.chatCalls
        #expect(calls.map { $0.1 } == [0, 50, 100, 150, 200])
        #expect(choices.chats.items?.isEmpty == true)
        #expect(choices.hasMoreChats)
    }

    @Test func morePagesAddNewChats() async throws {
        let initial = try choiceChat("initial", updatedAt: choiceOld)
        let next = try choiceChat("next", updatedAt: choiceNew)
        let ignored = try (1..<50).map { try choiceChat("ignored-\($0)", ownerID: "other") }
        let fake = FakeAutomationChoices()
        await fake.setChatsResults([.success([initial] + ignored), .success([next, initial])])
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)
        await choices.loadChats(organizationID: choiceA, search: "")
        #expect(choices.hasMoreChats)

        await choices.loadMoreChats()

        #expect(choices.chats.items?.map(\.id) == ["next", "initial"])
        let calls = await fake.chatCalls
        #expect(calls.map { $0.1 } == [0, 50])
        #expect(!choices.hasMoreChats)
    }

    @Test func failedMoreKeepsTheList() async throws {
        let initial = try choiceChat("initial")
        let ignored = try (1..<50).map { try choiceChat("ignored-\($0)", ownerID: "other") }
        let fake = FakeAutomationChoices()
        await fake.setChatsResults([.success([initial] + ignored), .failure(choiceError(500))])
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)
        await choices.loadChats(organizationID: choiceA, search: "")

        await choices.loadMoreChats()

        #expect(choices.moreChatsFailed)
        #expect(choices.chats.items?.map(\.id) == ["initial"])
        #expect(choices.hasMoreChats)
        #expect(!choices.isLoadingMoreChats)
    }

    @Test func lateOldSearchAnswerIsDropped() async throws {
        let oldChat = try choiceChat("old")
        let newChat = try choiceChat("new", updatedAt: choiceNew)
        let fake = FakeAutomationChoices()
        await fake.holdChats()
        let choices = AutomationChoices(service: await fake.service(), userID: choiceUser)

        let old = Task { await choices.loadChats(organizationID: choiceA, search: "old") }
        try await waitForChoice { await fake.heldChatCount == 1 }
        let new = Task { await choices.loadChats(organizationID: choiceA, search: "new") }
        try await waitForChoice { await fake.heldChatCount == 2 }
        await fake.releaseChat(.success([newChat]), at: 1)
        await new.value
        await fake.releaseChat(.success([oldChat]))
        await old.value

        #expect(choices.chats.items?.map(\.id) == ["new"])
    }
}
