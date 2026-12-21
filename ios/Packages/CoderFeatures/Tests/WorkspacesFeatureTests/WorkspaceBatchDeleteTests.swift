import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Batch delete")
struct WorkspaceBatchDeleteTests {
    private func resources(_ batch: WorkspaceBatchModel) throws -> WorkspaceBatchDeleteReview {
        let warning = try #require(batch.deleteReview)
        #expect(warning.step == .consequences)
        batch.proceedDelete(warning)
        let names = try #require(batch.deleteReview)
        #expect(names.step == .workspaces)
        batch.proceedDelete(names)
        let resources = try #require(batch.deleteReview)
        #expect(resources.step == .resources)
        return resources
    }

    @Test("A row menu can only review that workspace and rechecks eligibility after refresh")
    func rowMenu() async throws {
        let first = try batchWorkspace("a", .running)
        let second = try batchWorkspace("b", .stopped)
        let fleet = Fleet([first, second])
        let batch = await makeBatch(fleet)
        fleet.change("a") { $0.latestBuild.status = .pending }
        await batch.list.refresh()
        batch.reviewDelete(first)
        #expect(!batch.isSelecting)
        #expect(batch.deleteReview == nil)

        batch.reviewDelete(second)
        let review = try #require(batch.deleteReview)
        #expect(review.step == .consequences)
        #expect(review.targets.map(\.id) == ["b"])
        #expect(!fleet.log.calls.contains { $0.hasPrefix("delete") })
    }

    @Test("Review every checked owner, latest use and resource (including hidden); only the current final tap sends")
    func review() async throws {
        let fleet = Fleet([
            try batchWorkspace("a", .running) {
                $0.latestBuild.resources[0].hide = true
                $0.lastUsedAt = timestamp(referenceNow)
            },
            try batchWorkspace("b", .stopped) {
                $0.ownerID = "other"
                $0.ownerName = "alex"
                $0.latestBuild.resources.removeLast()
                $0.lastUsedAt = timestamp(referenceNow.addingTimeInterval(30))
            },
            try batchWorkspace("c", .pending), try batchWorkspace("d", .deleting),
        ])
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.toggleSelectAll()
        batch.perform(.delete)
        let warning = try #require(batch.deleteReview)
        batch.proceedDelete(warning)
        batch.proceedDelete(warning)
        let names = try #require(batch.deleteReview)
        #expect(names.step == .workspaces)
        #expect(names.targets.map(\.name) == ["a", "b"])
        #expect(names.ownerCount == 2)
        #expect(names.lastUsed == referenceNow.addingTimeInterval(30))
        batch.proceedDelete(names)
        let final = try #require(batch.deleteReview)
        #expect(final.buttonTitle == "Delete 2 workspaces and 3 resources")
        #expect(final.groups.map(\.type) == ["docker_container", "docker_volume"])
        #expect(final.groups.map(\.count) == [2, 1])
        #expect(!batch.isRunning)
        batch.cancelDelete()
        batch.perform(.delete)
        let fresh = try resources(batch)
        batch.proceedDelete(final)
        #expect(!batch.isRunning)
        #expect(fleet.log.calls == ["list"])
        batch.proceedDelete(fresh)
        batch.proceedDelete(fresh)
        await until { !batch.isRunning && fleet.log.calls.filter { $0 == "list" }.count == 2 }
        #expect(fleet.log.calls.filter { $0.hasPrefix("delete") }.sorted() == ["delete a", "delete b"])
        #expect(!batch.isSelecting)
    }

    @Test("No delete if checks change or a refresh replaces one resource even at the same count")
    func invalidated() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .stopped)])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        batch.perform(.delete)
        let final = try resources(batch)
        batch.toggleSelectAll()
        batch.proceedDelete(final)
        #expect(!batch.isRunning)
        #expect(batch.deleteReview == nil)
        batch.perform(.delete)
        let changed = try resources(batch)
        fleet.change("b") { $0.latestBuild.resources[0].id = "new" }
        await batch.list.refresh()
        batch.proceedDelete(changed)
        #expect(!batch.isRunning)
        #expect(!fleet.log.calls.contains { $0.hasPrefix("delete") })
    }

    @Test("A fresh read tolerates order changes but skips a replaced resource or a now pending workspace")
    func preflight() async throws {
        let fleet = Fleet(try ["same", "replaced", "pending"].map { try batchWorkspace($0, .running) })
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.toggleSelectAll()
        batch.perform(.delete)
        let final = try resources(batch)
        fleet.change("same") { $0.latestBuild.resources.reverse() }
        fleet.change("replaced") { $0.latestBuild.resources[0].id = "another" }
        fleet.change("pending") { $0.latestBuild.status = .pending }
        batch.proceedDelete(final)
        await until { !batch.isRunning }
        #expect(fleet.log.calls.filter { $0.hasPrefix("delete") } == ["delete same"])
        #expect(batch.summary?.notStarted.map(\.id) == ["replaced", "pending"])
    }

    @Test("Retry reviews only still-checked failures and never includes newly selected rows")
    func retry() async throws {
        let fleet = Fleet(try ["ok", "fail", "other"].map { try batchWorkspace($0, .stopped) { $0.latestBuild.resources = [] } })
        fleet.fail(["fail"])
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.setSelection(["ok", "fail"])
        batch.perform(.delete)
        batch.proceedDelete(try resources(batch))
        await until { !batch.isRunning }
        #expect(batch.selection == ["fail"])
        batch.setSelection(["fail", "other"])
        fleet.fail([])
        batch.retry()
        #expect(!batch.isRunning)
        let retry = try resources(batch)
        #expect(retry.targets.map(\.id) == ["fail"])
        #expect(retry.buttonTitle == "Delete 1 workspace and 0 resources")
        batch.proceedDelete(retry)
        await until { !batch.isRunning }
        #expect(fleet.log.calls.filter { $0.hasPrefix("delete") }.sorted() == ["delete fail", "delete fail", "delete ok"])
    }

    @Test("Cancel Remaining during a preflight leaves even a throwing read not started", arguments: [true, false])
    func cancel(throwsOnRead: Bool) async throws {
        let fleet = Fleet([try batchWorkspace("a", .running)])
        fleet.hold()
        if throwsOnRead { fleet.fail(["a"]) }
        let batch = await makeBatch(fleet) { service in
            service.workspace = { _, name in try await fleet.request("read", name) { $0 } }
        }
        batch.begin(selecting: "a")
        batch.perform(.delete)
        batch.proceedDelete(try resources(batch))
        await until { fleet.inFlight == 1 }
        batch.cancelRemaining()
        fleet.open()
        await until { !batch.isRunning }
        #expect(batch.outcomes["a"] == .notStarted)
        #expect(!fleet.log.calls.contains("delete a"))
        batch.retry()
        #expect(batch.deleteReview?.step == .consequences)
    }

    @Test("Demo keeps Favorites but cannot open deletion even via the action model")
    func demo() async throws {
        let batch = await makeBatch(Fleet([try batchWorkspace("a", .running)]))
        let demo = WorkspaceBatchModel(list: batch.list, actions: batch.actions, allowsDelete: false)
        demo.begin(selecting: "a")
        demo.perform(.delete)
        #expect(demo.deleteReview == nil)
        #expect(demo.eligible(.favorite).count == 1)
    }
}
