import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

/// The server's builds, newest first; pages fail once when asked.
final class BuildServer: @unchecked Sendable {
    private let lock = NSLock()
    private var builds: [WorkspaceBuild]
    private var failures: Set<Int> = []

    init(_ builds: [WorkspaceBuild]) { self.builds = builds }

    func prepend(_ build: WorkspaceBuild) { lock.withLock { builds.insert(build, at: 0) } }
    func failOnce(offset: Int) { lock.withLock { _ = failures.insert(offset) } }

    func page(limit: Int, offset: Int) throws -> [WorkspaceBuild] {
        try lock.withLock {
            if failures.remove(offset) != nil { throw URLError(.timedOut) }
            return Array(builds.dropFirst(offset).prefix(limit))
        }
    }
}

@MainActor
@Suite("Build history (HistorySidebar.tsx, queries/workspaceBuilds.ts)")
struct BuildHistoryModelTests {
    struct Harness {
        let model: BuildHistoryModel
        let server: BuildServer
        let log: CallLog
        let cache: QueryCache
    }

    func builds(_ count: Int, from workspace: Workspace) -> [WorkspaceBuild] {
        (0..<count).map { index in
            build(from: workspace, number: 100 - index, transition: index.isMultiple(of: 2) ? .start : .stop, job: .succeeded)
        }
    }

    func harness(_ count: Int) throws -> Harness {
        let workspace = try Fixture.workspace()
        let server = BuildServer(builds(count, from: workspace))
        let log = CallLog()
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in workspace }
        )
        service.builds = { id, limit, offset in
            log.append("builds \(id) \(limit) \(offset)")
            return try server.page(limit: limit, offset: offset)
        }
        service.buildLogs = { id in
            log.append("logs \(id)")
            return []
        }
        let cache = QueryCache()
        let model = BuildHistoryModel(
            workspaceID: workspace.id, workspaceKey: .workspaceByOwnerAndName(owner: workspace.ownerName, name: workspace.name),
            cache: cache, service: service, sleep: { _ in }
        )
        return Harness(model: model, server: server, log: log, cache: cache)
    }

    @Test("The first page reads 25 builds from the start")
    func firstPageLoads25() async throws {
        let h = try harness(60)
        h.model.start()
        await until { h.model.builds?.count == 25 }
        #expect(h.log.calls == ["builds \(h.model.workspaceID) 25 0"])
        #expect(h.model.builds?.first?.buildNumber == 100)
        #expect(h.model.hasMore)
        h.model.stop()
    }

    @Test("Show more builds reads the next 25")
    func showMoreRequestsNextOffset() async throws {
        let h = try harness(60)
        h.model.start()
        await until { h.model.builds?.count == 25 }
        h.model.showMore()
        #expect(h.model.isLoadingMore)
        await until { h.model.builds?.count == 50 }
        #expect(!h.model.isLoadingMore)
        h.model.showMore()
        await until { h.model.builds?.count == 60 }
        let id = h.model.workspaceID
        #expect(h.log.calls == ["builds \(id) 25 0", "builds \(id) 25 25", "builds \(id) 25 50"])
        #expect(!h.model.hasMore)
        h.model.stop()
    }

    @Test("A page shorter than 25 ends the list")
    func shortPageEndsPaging() async throws {
        let h = try harness(7)
        h.model.start()
        await until { h.model.builds?.count == 7 }
        #expect(!h.model.hasMore)
        h.model.stop()
    }

    @Test("A failed later page keeps the rows, and Retry reads that page again")
    func failedPageKeepsRowsAndRetries() async throws {
        let h = try harness(30)
        h.server.failOnce(offset: 25)
        h.model.start()
        await until { h.model.builds?.count == 25 }
        h.model.showMore()
        await until { h.model.loadMoreFailed }
        #expect(h.model.builds?.count == 25)
        h.model.retry()
        await until { h.model.builds?.count == 30 }
        #expect(!h.model.loadMoreFailed)
        let id = h.model.workspaceID
        #expect(h.log.calls == ["builds \(id) 25 0", "builds \(id) 25 25", "builds \(id) 25 25"])
        h.model.stop()
    }

    @Test("A failed first page shows its error until Retry reads it")
    func failedFirstPageRetries() async throws {
        let h = try harness(3)
        h.server.failOnce(offset: 0)
        h.model.start()
        await until { h.model.state.status == .error }
        #expect(h.model.builds == nil)
        #expect(!h.model.loadMoreFailed)
        h.model.retry()
        await until { h.model.builds?.count == 3 }
        h.model.stop()
    }

    @Test("A new build appears at the top when the detail invalidates the history")
    func newBuildRefreshesFirstPage() async throws {
        let workspace = try Fixture.workspace()
        let h = try harness(3)
        h.model.start()
        await until { h.model.builds?.count == 3 }
        h.server.prepend(build(from: workspace, number: 101, transition: .start, job: .running))
        h.cache.invalidate(.workspaceBuilds(workspaceID: workspace.id))
        await until { h.model.builds?.first?.buildNumber == 101 }
        #expect(h.model.builds?.count == 4)
        h.model.stop()
    }

    @Test("Rows read who built and why, like WorkspaceBuildData")
    func rowLabels() throws {
        let workspace = try Fixture.workspace()
        var start = build(from: workspace, number: 1, transition: .start, job: .succeeded)
        start.initiatorName = "alice"
        start.reason = .sshConnection
        start.createdAt = Timestamp(date: referenceNow.addingTimeInterval(-3600))
        let row = BuildHistoryRow(start)
        #expect(row.title == "Start by alice")
        #expect(row.reason == "SSH connection")
        #expect(row.accessibilityLabel(now: referenceNow) == "Start by alice, Succeeded, build reason: SSH connection, an hour ago")

        var failed = start
        failed.job.status = .failed
        #expect(BuildHistoryRow(failed).accessibilityLabel(now: referenceNow) == "Start by alice, Failed, build reason: SSH connection, an hour ago")

        var stop = start
        stop.transition = .stop
        stop.reason = .autostop
        #expect(BuildHistoryRow(stop).title == "Stop by Coder")
        #expect(BuildHistoryRow(stop).reason == nil)

        var resume = start
        resume.reason = .unknown("task_resume")
        #expect(BuildHistoryRow(resume).title == "Start by alice")
        #expect(BuildHistoryRow(resume).reason == "Task resume")

        var pause = stop
        pause.reason = .unknown("task_auto_pause")
        #expect(BuildHistoryRow(pause).title == "Stop by Coder")

        var dashboardStop = stop
        dashboardStop.reason = .dashboard
        #expect(BuildHistoryRow(dashboardStop).title == "Stop by alice")
        #expect(BuildHistoryRow(dashboardStop).reason == nil)

        var other = start
        other.reason = .unknown("something_new")
        #expect(BuildHistoryRow(other).title == "Start")
        #expect(BuildHistoryRow(other).reason == nil)
    }

    @Test("A row opens its build, which reads a finished build's log")
    func rowOpensBuildDetail() async throws {
        let h = try harness(3)
        h.model.start()
        await until { h.model.builds?.count == 3 }
        let picked = try #require(h.model.builds?[1])
        h.model.open(picked)
        let detail = try #require(h.model.openBuild)
        #expect(detail.buildID == picked.id)
        #expect(detail.build.buildNumber == picked.buildNumber)
        detail.start()
        await until { h.log.calls.contains("logs \(picked.id)") }
        #expect(detail.log.buildID == picked.id)
        detail.stop()
        h.model.stop()
    }
}
