import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let pageOrganizationID = "0a000000-0000-4000-8000-000000000001"
private let pageAutomationID = "0f000000-0000-4000-8000-000000000001"
private let pageOwnerID = "0b000000-0000-4000-8000-000000000001"

private func decodePage<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func pageError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private func pageAutomation(
    name: String = "Automation", targetMode: String = "unknown",
    modelID: String? = nil, projectID: String? = nil
) throws -> Automation {
    var row: [String: Any] = [
        "id": pageAutomationID, "organization_id": pageOrganizationID,
        "owner_id": pageOwnerID, "name": name, "kind": "schedule",
        "enabled": true, "target_mode": targetMode,
    ]
    if let modelID { row["new_chat_model_config_id"] = modelID }
    if let projectID { row["project_id"] = projectID }
    return try decodePage(Automation.self, row)
}

@MainActor
private final class PageServiceFake {
    var automationResult: Result<Automation, APIError>?
    var listResult: Result<[Automation], APIError>?
    var modelNameResult: Result<String?, APIError>?
    var projectNameResult: Result<String?, APIError>?
    var automationCallCount = 0
    var listCallCount = 0
    var modelNameIDs: [String] = []
    var projectNameIDs: [String] = []
    private var holdsAutomations = false
    private var heldAutomations: [CheckedContinuation<Automation, APIError>] = []

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { throw URLError(.badServerResponse) },
            list: { id, filter in try await self.list(id, filter) },
            authorize: { _ in throw URLError(.badServerResponse) },
            automation: { ref in try await self.automation(ref) },
            setEnabled: { _, _ in throw URLError(.badServerResponse) },
            run: { _ in throw URLError(.badServerResponse) },
            delete: { _ in throw URLError(.badServerResponse) },
            create: { _, _ in throw URLError(.badServerResponse) },
            edit: { _, _ in throw URLError(.badServerResponse) },
            modelName: { org, id in try await self.modelName(org, id) },
            projectName: { id in try await self.projectName(id) },
            canCreate: { _ in [] },
            models: { _ in [] },
            projects: { [] },
            chats: { _, _ in [] }
        )
    }

    func automation(_: AutomationRef) async throws -> Automation {
        automationCallCount += 1
        if holdsAutomations {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Automation, APIError>) in
                heldAutomations.append(continuation)
            }
        }
        guard let automationResult else { throw URLError(.badServerResponse) }
        return try automationResult.get()
    }

    func holdAutomations() {
        holdsAutomations = true
    }

    var heldAutomationCount: Int {
        heldAutomations.count
    }

    func releaseAutomation(_ result: Result<Automation, APIError>, at index: Int) {
        guard heldAutomations.indices.contains(index) else { return }
        let continuation = heldAutomations.remove(at: index)
        switch result {
        case .success(let row):
            continuation.resume(returning: row)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func list(_: String, _: AutomationFilter) async throws -> [Automation] {
        listCallCount += 1
        guard let listResult else { throw URLError(.badServerResponse) }
        return try listResult.get()
    }

    func modelName(_: String, _ modelID: String) async throws -> String? {
        modelNameIDs.append(modelID)
        guard let modelNameResult else { throw URLError(.badServerResponse) }
        return try modelNameResult.get()
    }

    func projectName(_ projectID: String) async throws -> String? {
        projectNameIDs.append(projectID)
        guard let projectNameResult else { throw URLError(.badServerResponse) }
        return try projectNameResult.get()
    }
}

@MainActor
private func makePageModel(_ fake: PageServiceFake, known: Automation? = nil) -> AutomationPageModel {
    AutomationPageModel(
        ref: AutomationRef(organizationID: pageOrganizationID, id: pageAutomationID),
        known: known, service: fake.service()
    )
}

private struct PageWaitTimeout: Error {}

@MainActor
private func waitForPage(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw PageWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
@Suite("Automation page")
struct AutomationPageModelTests {
    @Test("The known row is shown before the first answer") func knownRow() async throws {
        let known = try pageAutomation(name: "Known")
        let loaded = try pageAutomation(name: "Loaded")
        let fake = PageServiceFake()
        fake.automationResult = .success(loaded)
        let model = makePageModel(fake, known: known)
        #expect(model.automation == known)
        await model.refresh()
        #expect(model.automation == loaded)
    }

    @Test("404 fallback states") func fallback() async throws {
        let row = try pageAutomation(name: "Loaded")
        let withRow = PageServiceFake()
        withRow.automationResult = .failure(pageError(404))
        withRow.listResult = .success([row])
        let first = makePageModel(withRow)
        await first.refresh()
        #expect(first.automation == row && !first.isGone && !first.isUnavailable)

        let empty = PageServiceFake()
        empty.automationResult = .failure(pageError(404))
        empty.listResult = .success([])
        let second = makePageModel(empty)
        await second.refresh()
        #expect(second.isGone && !second.failed)
        let calls = empty.automationCallCount
        await second.refresh()
        #expect(empty.automationCallCount == calls && empty.listCallCount == 1)

        let unavailable = PageServiceFake()
        unavailable.automationResult = .failure(pageError(404))
        unavailable.listResult = .failure(pageError(404))
        let third = makePageModel(unavailable)
        await third.refresh()
        #expect(third.isUnavailable && !third.failed)
        unavailable.automationResult = .success(row)
        await third.refresh()
        #expect(!third.isUnavailable && !third.failed)
    }

    @Test("A failure keeps the row and a success clears it") func failure() async throws {
        let known = try pageAutomation(name: "Known")
        let loaded = try pageAutomation(name: "Loaded")
        let fake = PageServiceFake()
        fake.automationResult = .failure(pageError(500))
        let model = makePageModel(fake, known: known)
        await model.refresh()
        #expect(model.failed && model.automation == known)
        fake.automationResult = .success(loaded)
        await model.refresh()
        #expect(!model.failed && model.automation == loaded)
    }

    @Test("Model names retry and follow target changes") func modelNames() async throws {
        let first = try pageAutomation(targetMode: "new_chat", modelID: "model-a")
        let second = try pageAutomation(targetMode: "new_chat", modelID: "model-b")
        let fake = PageServiceFake()
        fake.automationResult = .success(first)
        fake.modelNameResult = .success("Model A")
        let model = makePageModel(fake)
        await model.refresh()
        #expect(model.modelName == .name("Model A"))
        await model.refresh()
        #expect(model.modelName == .name("Model A") && fake.modelNameIDs.count == 1)
        fake.automationResult = .success(second)
        fake.modelNameResult = .failure(pageError(500))
        await model.refresh()
        #expect(model.modelName == nil)
        fake.modelNameResult = .success("Model B")
        await model.refresh()
        #expect(model.modelName == .name("Model B"))
        #expect(fake.modelNameIDs == ["model-a", "model-b", "model-b"])
        #expect(fake.projectNameIDs.isEmpty)
    }

    @Test("Missing and absent names avoid extra requests") func absentNames() async throws {
        let missing = try pageAutomation(targetMode: "new_chat", modelID: "model-a", projectID: "project-a")
        let noNames = try pageAutomation(targetMode: "new_chat")
        let fake = PageServiceFake()
        fake.automationResult = .success(missing)
        fake.modelNameResult = .success(nil)
        fake.projectNameResult = .success("Project A")
        let model = makePageModel(fake)
        await model.refresh()
        #expect(model.modelName == .missing && model.projectName == .name("Project A"))
        fake.automationResult = .success(noNames)
        await model.refresh()
        #expect(model.modelName == .missing && model.projectName == nil)
        #expect(fake.modelNameIDs.count == 1 && fake.projectNameIDs.count == 1)
    }

    @Test("An older page answer cannot replace a newer one") func overlappingPages() async throws {
        let old = try pageAutomation(name: "old")
        let new = try pageAutomation(name: "new")
        let fake = PageServiceFake()
        fake.holdAutomations()
        let model = makePageModel(fake)
        let first = Task { await model.refresh() }
        try await waitForPage { fake.heldAutomationCount == 1 }
        let second = Task { await model.refresh() }
        try await waitForPage { fake.heldAutomationCount == 2 }

        fake.releaseAutomation(.success(new), at: 1)
        await second.value
        fake.releaseAutomation(.success(old), at: 0)
        await first.value

        #expect(model.automation == new)
    }

    @Test("An older page failure cannot replace a newer answer") func overlappingPageFailure() async throws {
        let new = try pageAutomation(name: "new")
        let fake = PageServiceFake()
        fake.holdAutomations()
        let model = makePageModel(fake)
        let first = Task { await model.refresh() }
        try await waitForPage { fake.heldAutomationCount == 1 }
        let second = Task { await model.refresh() }
        try await waitForPage { fake.heldAutomationCount == 2 }

        fake.releaseAutomation(.success(new), at: 1)
        await second.value
        fake.releaseAutomation(.failure(pageError(500)), at: 0)
        await first.value

        #expect(model.automation == new)
        #expect(!model.failed)
    }
}
