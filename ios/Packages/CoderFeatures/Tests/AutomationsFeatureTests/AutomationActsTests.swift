import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let actOrganizationID = "0a000000-0000-4000-8000-000000000001"
private let actOwnerID = "0b000000-0000-4000-8000-000000000001"
private let actAutomationIDA = "0f000000-0000-4000-8000-000000000001"
private let actChatID = "0c000000-0000-4000-8000-000000000001"

private func actDecode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func actError(_ status: Int, message: String? = nil, detail: String? = nil) -> APIError {
    .http(status: status, response: message.map { APIErrorResponse(message: $0, detail: detail) }, body: nil)
}

private func actRunJSON(at: String? = "2026-01-02T00:00:00Z") -> [String: Any] {
    var value: [String: Any] = ["outcome": "accepted", "reason": "", "chat_id": actChatID]
    if let at { value["at"] = at }
    return value
}

private func actRun(at: String? = "2026-01-02T00:00:00Z") throws -> AutomationRun {
    try actDecode(AutomationRun.self, actRunJSON(at: at))
}

private func actAutomation(
    name: String = "Automation", isEnabled: Bool = true, lastRun: [String: Any]? = nil
) throws -> Automation {
    var value: [String: Any] = [
        "id": actAutomationIDA, "organization_id": actOrganizationID, "owner_id": actOwnerID,
        "name": name, "kind": "schedule", "enabled": isEnabled,
    ]
    if let lastRun { value["last_run"] = lastRun }
    return try actDecode(Automation.self, value)
}

private func actOrganization() throws -> Organization {
    try actDecode(Organization.self, [
        "id": actOrganizationID, "name": "Organization", "display_name": "", "icon": "", "description": "",
        "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        "is_default": true, "default_org_member_roles": [String](),
    ])
}

private actor ActServiceFake {
    private var organizationsAnswer: Result<[Organization], APIError> = .success([])
    private var listAnswer: Result<[Automation], APIError> = .success([])
    private var automationAnswer: Result<Automation, APIError> = .failure(actError(500))
    private var enabledAnswer: Result<Automation, APIError> = .failure(actError(500))
    private var runAnswer: Result<AutomationRun, APIError> = .failure(actError(500))
    private var deleteAnswer: Result<Void, APIError> = .success(())
    private var holdsLists = false
    private var heldLists: [CheckedContinuation<[Automation], APIError>] = []
    private(set) var enabledCalls = 0
    private(set) var runCalls = 0
    private(set) var deleteCalls = 0
    private(set) var automationCalls = 0
    private(set) var listCalls = 0

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { try await self.organizations() },
            list: { id, filter in try await self.list(id, filter) },
            authorize: { _ in [:] },
            automation: { ref in try await self.automation(ref) },
            setEnabled: { ref, enabled in try await self.setEnabled(ref, enabled) },
            run: { ref in try await self.run(ref) },
            delete: { ref in try await self.delete(ref) },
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

    func setOrganizationsAnswer(_ result: Result<[Organization], APIError>) {
        organizationsAnswer = result
    }

    func setListAnswer(_ result: Result<[Automation], APIError>) {
        listAnswer = result
    }

    func setAutomationAnswer(_ result: Result<Automation, APIError>) {
        automationAnswer = result
    }

    func setEnabledAnswer(_ result: Result<Automation, APIError>) {
        enabledAnswer = result
    }

    func setRunAnswer(_ result: Result<AutomationRun, APIError>) {
        runAnswer = result
    }

    func setDeleteAnswer(_ result: Result<Void, APIError>) {
        deleteAnswer = result
    }

    func holdLists() {
        holdsLists = true
    }

    var heldListCount: Int {
        heldLists.count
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

    func organizations() async throws -> [Organization] {
        try organizationsAnswer.get()
    }

    func list(_: String, _: AutomationFilter) async throws -> [Automation] {
        listCalls += 1
        if holdsLists {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<[Automation], APIError>) in
                heldLists.append(continuation)
            }
        }
        return try listAnswer.get()
    }

    func automation(_: AutomationRef) async throws -> Automation {
        automationCalls += 1
        return try automationAnswer.get()
    }

    func setEnabled(_: AutomationRef, _: Bool) async throws -> Automation {
        enabledCalls += 1
        return try enabledAnswer.get()
    }

    func run(_: AutomationRef) async throws -> AutomationRun {
        runCalls += 1
        return try runAnswer.get()
    }

    func delete(_: AutomationRef) async throws {
        deleteCalls += 1
        try deleteAnswer.get()
    }
}

private func setActFind(_ fake: ActServiceFake, _ found: AutomationFound?) async {
    guard let found else {
        await fake.setAutomationAnswer(.failure(actError(500)))
        return
    }
    switch found {
    case .row(let row):
        await fake.setAutomationAnswer(.success(row))
    case .deleted:
        await fake.setAutomationAnswer(.failure(actError(404)))
        await fake.setListAnswer(.success([]))
    case .unavailable:
        await fake.setAutomationAnswer(.failure(actError(404)))
        await fake.setListAnswer(.failure(actError(404)))
    }
}

@MainActor
private func makeActs(_ fake: ActServiceFake) async -> (AutomationActs, AutomationFeed) {
    let feed = AutomationFeed(service: await fake.service())
    return (AutomationActs(feed: feed), feed)
}

private struct ActWaitTimeout: Error {}

@MainActor
private func waitForActs(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw ActWaitTimeout() }
        await Task.yield()
    }
}

private func expectedNotFound(_ act: AutomationAct, _ answer: AutomationFound?) -> AutomationActResult {
    guard let answer else { return .lost(act) }
    switch answer {
    case .row:
        return .notDone(act, message: nil, detail: nil)
    case .deleted:
        return act == .delete ? .did(.delete) : .gone
    case .unavailable:
        return .unavailable
    }
}

@MainActor
@Suite("Automation acts")
struct AutomationActsTests {
    @Test("pause and delete work") func successfulPauseAndDelete() async throws {
        let row = try actAutomation()
        let paused = try actAutomation(isEnabled: false)
        let fake = ActServiceFake()
        await fake.setEnabledAnswer(.success(paused))
        await fake.setDeleteAnswer(.success(()))
        let (acts, _) = await makeActs(fake)

        await acts.perform(row, .pause)
        #expect(acts.reports[row.ref] == nil)
        await acts.perform(row, .delete)

        #expect(acts.reports[row.ref]?.result == .did(.delete))
        #expect(await fake.enabledCalls == 1)
        #expect(await fake.deleteCalls == 1)
    }

    @Test("run publishes the accepted run") func successfulRun() async throws {
        let row = try actAutomation()
        let run = try actRun()
        let fake = ActServiceFake()
        await fake.setRunAnswer(.success(run))
        await fake.setAutomationAnswer(.success(row))
        let (acts, _) = await makeActs(fake)

        await acts.perform(row, .run)

        #expect(acts.reports[row.ref]?.result == .ran(run))
        #expect(acts.unsureRuns.isEmpty)
        #expect(await fake.runCalls == 1)
    }

    @Test("pause with the old state is not done") func pauseOldState() async throws {
        let row = try actAutomation(isEnabled: true)
        let fake = ActServiceFake()
        await fake.setEnabledAnswer(.success(row))
        let (acts, _) = await makeActs(fake)

        await acts.perform(row, .pause)

        #expect(acts.reports[row.ref]?.result == .notDone(.pause, message: nil, detail: nil))
    }

    @Test("run loss compares last run timestamps") func runLossTimestamps() async throws {
        let old = try actAutomation(lastRun: actRunJSON(at: "2026-01-02T00:00:00Z"))
        let older = try actAutomation(lastRun: actRunJSON(at: "2026-01-01T00:00:00Z"))
        let newerRun = try actRun(at: "2026-01-03T00:00:00Z")
        let newer = try actAutomation(lastRun: actRunJSON(at: "2026-01-03T00:00:00Z"))
        let noRun = try actAutomation()
        let cases: [(Automation, AutomationActResult)] = [
            (older, .mayHaveRun), (newer, .seenRun(newerRun)), (noRun, .mayHaveRun),
        ]

        for (found, expected) in cases {
            let fake = ActServiceFake()
            await fake.setRunAnswer(.failure(actError(500)))
            await fake.setAutomationAnswer(.success(found))
            let (acts, _) = await makeActs(fake)

            await acts.perform(old, .run)

            #expect(acts.reports[old.ref]?.result == expected)
            #expect(acts.unsureRuns.contains(old.ref))
            #expect(await fake.runCalls == 1)
        }
    }

    @Test("run 500 with an unknown row may have run") func run500Unknown() async throws {
        let row = try actAutomation()
        let fake = ActServiceFake()
        await fake.setRunAnswer(.failure(actError(500)))
        await fake.setAutomationAnswer(.failure(actError(500)))
        let (acts, _) = await makeActs(fake)

        await acts.perform(row, .run)

        #expect(acts.reports[row.ref]?.result == .mayHaveRun)
        #expect(acts.unsureRuns.contains(row.ref))
        #expect(await fake.runCalls == 1)
        #expect(await fake.automationCalls == 1)
    }

    @Test("pause loss handles every find answer") func pauseLossFindAnswers() async throws {
        let row = try actAutomation(isEnabled: true)
        let paused = try actAutomation(isEnabled: false)
        let answers: [AutomationFound?] = [.row(row), .row(paused), .deleted, .unavailable, nil]

        for answer in answers {
            let fake = ActServiceFake()
            await fake.setEnabledAnswer(.failure(actError(500)))
            await setActFind(fake, answer)
            let (acts, _) = await makeActs(fake)

            await acts.perform(row, .pause)

            let expected: AutomationActResult
            if let answer {
                switch answer {
                case .row(let found):
                    expected = found.isEnabled ? .stillAs(.pause) : .did(.pause)
                case .deleted:
                    expected = .gone
                case .unavailable:
                    expected = .lost(.pause)
                }
            } else {
                expected = .lost(.pause)
            }
            if expected == .did(.pause) {
                #expect(acts.reports[row.ref] == nil)
            } else {
                #expect(acts.reports[row.ref]?.result == expected)
            }
            #expect(await fake.enabledCalls == 1)
        }
    }

    @Test("delete loss handles every find answer") func deleteLossFindAnswers() async throws {
        let row = try actAutomation()
        let answers: [AutomationFound?] = [.row(row), .deleted, .unavailable, nil]

        for answer in answers {
            let fake = ActServiceFake()
            await fake.setDeleteAnswer(.failure(actError(500)))
            await setActFind(fake, answer)
            let (acts, _) = await makeActs(fake)

            await acts.perform(row, .delete)

            let expected: AutomationActResult
            if let answer {
                switch answer {
                case .row:
                    expected = .stillAs(.delete)
                case .deleted:
                    expected = .did(.delete)
                case .unavailable:
                    expected = .lost(.delete)
                }
            } else {
                expected = .lost(.delete)
            }
            #expect(acts.reports[row.ref]?.result == expected)
            #expect(await fake.deleteCalls == 1)
        }
    }

    @Test("an accepted run clears an unsure run") func acceptedRunClearsUnsure() async throws {
        let row = try actAutomation()
        let run = try actRun()
        let fake = ActServiceFake()
        await fake.setRunAnswer(.failure(actError(500)))
        await fake.setAutomationAnswer(.success(row))
        let (acts, _) = await makeActs(fake)
        await acts.perform(row, .run)
        #expect(acts.unsureRuns.contains(row.ref))

        await fake.setRunAnswer(.success(run))
        await acts.perform(row, .run)

        #expect(!acts.unsureRuns.contains(row.ref))
        #expect(acts.reports[row.ref]?.result == .ran(run))
        #expect(await fake.runCalls == 2)
    }

    @Test("404 handles every find answer for pause and delete") func notFoundFindAnswers() async throws {
        let row = try actAutomation()
        let answers: [AutomationFound?] = [.row(row), .deleted, .unavailable, nil]

        for act in [AutomationAct.pause, .delete] {
            for answer in answers {
                let fake = ActServiceFake()
                if act == .pause {
                    await fake.setEnabledAnswer(.failure(actError(404)))
                } else {
                    await fake.setDeleteAnswer(.failure(actError(404)))
                }
                await setActFind(fake, answer)
                let (acts, _) = await makeActs(fake)

                await acts.perform(row, act)

                #expect(acts.reports[row.ref]?.result == expectedNotFound(act, answer))
                if act == .pause {
                    #expect(await fake.enabledCalls == 1)
                } else {
                    #expect(await fake.deleteCalls == 1)
                }
            }
        }
    }

    @Test("409 keeps message detail and reads the row") func conflict() async throws {
        let row = try actAutomation()
        let fake = ActServiceFake()
        await fake.setEnabledAnswer(.failure(actError(409, message: "Message", detail: "Detail")))
        await fake.setAutomationAnswer(.success(row))
        let (acts, feed) = await makeActs(fake)

        await acts.perform(row, .pause)

        #expect(acts.reports[row.ref]?.result == .notDone(.pause, message: "Message", detail: "Detail"))
        #expect(feed.changes[row.ref] == .replaced(row))
        #expect(await fake.automationCalls == 1)
    }

    @Test("403 forgets cached access") func forbidden() async throws {
        let row = try actAutomation()
        let fake = ActServiceFake()
        await fake.setOrganizationsAnswer(.success([try actOrganization()]))
        await fake.setListAnswer(.success([row]))
        let (acts, feed) = await makeActs(fake)
        await feed.refresh()
        #expect(feed.access(for: row) != nil)

        await fake.setOrganizationsAnswer(.success([]))
        await fake.setEnabledAnswer(.failure(actError(403)))
        await fake.setAutomationAnswer(.success(row))
        await acts.perform(row, .pause)

        #expect(feed.access(for: row) == nil)
        #expect(await fake.enabledCalls == 1)
    }

    @Test("start clears running before the list refresh") func startRefreshDoesNotHoldRunning() async throws {
        let row = try actAutomation()
        let paused = try actAutomation(isEnabled: false)
        let fake = ActServiceFake()
        await fake.setOrganizationsAnswer(.success([try actOrganization()]))
        await fake.setListAnswer(.success([paused]))
        await fake.setEnabledAnswer(.success(paused))
        let (acts, feed) = await makeActs(fake)
        await fake.holdLists()

        acts.start(row, .pause)

        try await waitForActs {
            await fake.heldListCount == 1 && acts.running[row.ref] == nil
        }
        await fake.releaseList(.success([paused]))
        try await waitForActs { feed.isLoaded }
    }

    @Test("start twice sends once") func startTwice() async throws {
        let row = try actAutomation()
        let run = try actRun()
        let fake = ActServiceFake()
        await fake.setRunAnswer(.success(run))
        await fake.setAutomationAnswer(.success(row))
        let (acts, _) = await makeActs(fake)

        acts.start(row, .run)
        acts.start(row, .run)

        #expect(acts.running[row.ref] == .run)
        try await waitForActs {
            let calls = await fake.runCalls
            return calls == 1 && acts.running[row.ref] == nil
        }
        #expect(await fake.runCalls == 1)
    }
}
