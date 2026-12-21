import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import SkillsKit

private struct Failure: Error {}

private func failing(_ base: SkillsScope) -> SkillsScope {
    var scope = base
    scope.create = { _ in throw Failure() }
    scope.update = { _, _ in throw Failure() }
    scope.remove = { _ in throw Failure() }
    return scope
}

@MainActor
@Suite("Skill edits refresh other lists")
struct SkillsRefreshTests {
    @Test("Every finished mutation refreshes once and keeps its result")
    func successRefreshes() async throws {
        let recorder = SkillsRecorder()
        var refreshes = 0
        let refreshing = scope(recorder).refreshing(create: .success, update: .success, remove: .success) { refreshes += 1 }
        let created = try await refreshing.create(CreateSkillRequest(content: "body"))
        #expect(created.metadata.name == "new")
        let updated = try await refreshing.update("deploy", UpdateSkillRequest(enabled: false))
        #expect(updated.metadata.enabled == false)
        try await refreshing.remove("deploy")
        #expect(refreshes == 3)
        #expect(await recorder.creates.count == 1)
        #expect(await recorder.updates.count == 1)
        #expect(await recorder.removes == ["deploy"])
    }

    @Test("A failure refreshes only for settled timings and still throws")
    func failureFollowsTiming() async {
        var refreshes = 0
        let refreshing = failing(scope(SkillsRecorder())).refreshing(create: .success, update: .settled, remove: .success) {
            refreshes += 1
        }
        await #expect(throws: Failure.self) { _ = try await refreshing.create(CreateSkillRequest(content: "body")) }
        await #expect(throws: Failure.self) { try await refreshing.remove("deploy") }
        #expect(refreshes == 0)
        await #expect(throws: Failure.self) { _ = try await refreshing.update("deploy", UpdateSkillRequest(enabled: false)) }
        #expect(refreshes == 1)
    }
}
