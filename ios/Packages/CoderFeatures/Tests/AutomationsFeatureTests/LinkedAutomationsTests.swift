import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import AutomationsFeature

private let linkedOrganizationID = "0a000000-0000-4000-8000-000000000001"
private let linkedAutomationID = "0f000000-0000-4000-8000-000000000001"
private let linkedOwnerID = "0b000000-0000-4000-8000-000000000001"

private func linkedAutomation(
    id: String = UUID().uuidString,
    targetMode: String = "unknown",
    chatID: String? = nil
) throws -> Automation {
    var row: [String: Any] = [
        "id": id, "organization_id": linkedOrganizationID, "owner_id": linkedOwnerID,
        "name": "Automation", "kind": "schedule", "enabled": true, "target_mode": targetMode,
    ]
    if let chatID { row["target_chat_id"] = chatID }
    return try WireJSON.decoder.decode(Automation.self, from: JSONSerialization.data(withJSONObject: row))
}

private func linkedError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private actor LinkedAutomationsFake {
    private var result: Result<[Automation], APIError> = .success([])
    private var holds = false
    private var held: [CheckedContinuation<[Automation], APIError>] = []
    var calls: [(String, AutomationFilter)] = []
    var heldCount: Int { held.count }

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { throw URLError(.badServerResponse) },
            list: { id, filter in try await self.list(id, filter) },
            authorize: { _ in throw URLError(.badServerResponse) },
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

    func setResult(_ result: Result<[Automation], APIError>) {
        self.result = result
    }

    func hold() { holds = true }

    func list(_ id: String, _ filter: AutomationFilter) async throws -> [Automation] {
        calls.append((id, filter))
        if holds {
            return try await withCheckedThrowingContinuation { held.append($0) }
        }
        return try result.get()
    }

    func release(_ result: Result<[Automation], APIError>, at index: Int = 0) {
        let continuation = held.remove(at: index)
        switch result {
        case .success(let rows): continuation.resume(returning: rows)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

private struct LinkedWaitTimeout: Error {}

@MainActor
private func waitForLinkedHolds(_ fake: LinkedAutomationsFake, _ count: Int) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await fake.heldCount >= count { return }
        guard ContinuousClock.now < deadline else { throw LinkedWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
@Suite("Linked automations")
struct LinkedAutomationsTests {
    @Test("Only the chat target and creating automation are linked")
    func linkedRows() async throws {
        let chatID = "10000000-0000-4000-8000-000000000001"
        let creator = try linkedAutomation(id: linkedAutomationID)
        let target = try linkedAutomation(targetMode: "existing_chat", chatID: chatID)
        let other = try linkedAutomation(targetMode: "existing_chat", chatID: "10000000-0000-4000-8000-000000000002")
        let fake = LinkedAutomationsFake()
        await fake.setResult(.success([other, target, creator]))
        let model = LinkedAutomations(service: await fake.service())

        await model.load(chatID: chatID, organizationID: linkedOrganizationID, automationID: linkedAutomationID)

        #expect(model.rows?.map(\.id) == [target.id, creator.id])
        let calls = await fake.calls
        #expect(calls.count == 1)
        #expect(calls[0].0 == linkedOrganizationID)
        #expect(calls[0].1 == AutomationFilter())
    }

    @Test("A missing organization produces an empty result")
    func missing() async throws {
        let fake = LinkedAutomationsFake()
        await fake.setResult(.failure(linkedError(404)))
        let model = LinkedAutomations(service: await fake.service())

        await model.load(chatID: "chat", organizationID: linkedOrganizationID, automationID: nil)

        #expect(model.rows == [])
        #expect(!model.failed)
        #expect(!model.isLoading)
    }

    @Test("A failure keeps rows and a success clears failed")
    func failureThenSuccess() async throws {
        let row = try linkedAutomation(targetMode: "existing_chat", chatID: "chat")
        let fake = LinkedAutomationsFake()
        await fake.setResult(.success([row]))
        let model = LinkedAutomations(service: await fake.service())
        await model.load(chatID: "chat", organizationID: linkedOrganizationID, automationID: nil)

        await fake.setResult(.failure(linkedError(500)))
        await model.load(chatID: "chat", organizationID: linkedOrganizationID, automationID: nil)
        #expect(model.rows?.map(\.id) == [row.id])
        #expect(model.failed)

        await fake.setResult(.success([row]))
        await model.load(chatID: "chat", organizationID: linkedOrganizationID, automationID: nil)
        #expect(!model.failed)
        #expect(model.rows?.map(\.id) == [row.id])
    }

    @Test("Another chat clears rows before its answer")
    func changedChat() async throws {
        let row = try linkedAutomation(targetMode: "existing_chat", chatID: "first")
        let fake = LinkedAutomationsFake()
        await fake.setResult(.success([row]))
        let model = LinkedAutomations(service: await fake.service())
        await model.load(chatID: "first", organizationID: linkedOrganizationID, automationID: nil)
        await fake.hold()

        let next = Task { await model.load(chatID: "second", organizationID: linkedOrganizationID, automationID: nil) }
        try await waitForLinkedHolds(fake, 1)
        #expect(model.rows == nil)
        #expect(!model.failed)
        await fake.release(.success([]))
        await next.value
    }

    @Test("An answer for the previous chat is dropped")
    func staleAnswer() async throws {
        let old = try linkedAutomation(targetMode: "existing_chat", chatID: "first")
        let new = try linkedAutomation(targetMode: "existing_chat", chatID: "second")
        let fake = LinkedAutomationsFake()
        await fake.hold()
        let model = LinkedAutomations(service: await fake.service())
        let first = Task { await model.load(chatID: "first", organizationID: linkedOrganizationID, automationID: nil) }
        try await waitForLinkedHolds(fake, 1)
        let second = Task { await model.load(chatID: "second", organizationID: linkedOrganizationID, automationID: nil) }
        try await waitForLinkedHolds(fake, 2)

        await fake.release(.success([new]), at: 1)
        await second.value
        await fake.release(.success([old]), at: 0)
        await first.value

        #expect(model.rows?.map(\.id) == [new.id])
    }
}
