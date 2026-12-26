import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Build #N (WorkspaceBuildPageView.tsx)")
struct WorkspaceBuildDetailModelTests {
    struct Harness {
        let model: WorkspaceBuildDetailModel
        let cache: QueryCache
        let key: QueryKey
        let log: CallLog
    }

    func harness(_ build: WorkspaceBuild, latest workspace: Workspace? = nil, configure: (inout WorkspacesService) -> Void = { _ in }) throws -> Harness {
        let log = CallLog()
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.timedOut) }
        )
        service.buildLogs = { id in
            log.append("logs \(id)")
            return [try BuildLogModelTests.decoded(1)]
        }
        service.watchBuildLogs = { id, _ in
            log.append("watch \(id)")
            return AsyncStream { _ in }
        }
        service.timings = { id in
            log.append("timings \(id)")
            return WorkspaceBuildTimings()
        }
        configure(&service)
        let cache = QueryCache()
        let key = QueryKey.workspaceByOwnerAndName(owner: build.workspaceOwnerName, name: build.workspaceName)
        if let workspace { cache.setData(key, as: Workspace.self) { _ in workspace } }
        let model = WorkspaceBuildDetailModel(build: build, workspaceKey: key, cache: cache, service: service, sleep: { _ in })
        return Harness(model: model, cache: cache, key: key, log: log)
    }

    func finished(_ transition: WorkspaceTransition = .start, job: ProvisionerJobStatus = .succeeded, seconds: TimeInterval = 42) throws -> WorkspaceBuild {
        var build = build(from: try Fixture.workspace(), number: 7, transition: transition, job: job)
        build.createdAt = Timestamp(date: referenceNow)
        build.job.startedAt = Timestamp(date: referenceNow)
        build.job.completedAt = Timestamp(date: referenceNow.addingTimeInterval(seconds))
        return build
    }

    @Test("Stats read the workspace, version, duration, start and action")
    func statsFromBuild() throws {
        let build = try finished()
        let h = try harness(build)
        #expect(h.model.title == "Build #7")
        let stats = h.model.stats(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(stats.map(\.label) == ["Workspace", "Template version", "Duration", "Started at", "Action"])
        #expect(stats.map(\.value) == [build.workspaceName, build.templateVersionName, "42 seconds", "Nov 18, 2026 at 11:06\u{202F}AM", "Start"])

        #expect(WorkspaceBuildDetailModel.duration(try finished(seconds: 1.4)) == "1 second")
        var running = build
        running.job.completedAt = nil
        #expect(WorkspaceBuildDetailModel.duration(running) == "In progress")
    }

    @Test("A finished build reads its log once and its timings")
    func finishedBuildReadsLogOnce() async throws {
        let build = try finished()
        let h = try harness(build)
        h.model.start()
        await until { !h.model.log.logs.isEmpty && h.model.timings.timeline != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.log.calls.filter { $0.hasPrefix("logs") || $0.hasPrefix("watch") } == ["logs \(build.id)"])
        #expect(h.log.calls.contains("timings \(build.id)"))
        h.model.stop()
    }

    @Test("A build whose reads settle with no stages to draw hides its timeline")
    func emptyTimingsHideTimeline() async throws {
        let h = try harness(try finished(.stop))
        #expect(!h.model.timings.hasNoTimeline)
        h.model.start()
        await until { h.model.timings.hasNoTimeline }
        #expect(h.model.timings.timeline?.isLoading == true)
        h.model.stop()
    }

    @Test("Timings left mid-poll read again when the screen returns, keeping the timeline")
    func pollingResumesAfterReappear() async throws {
        let build = try finished()
        #expect(ExpectedTimings(build, isLatest: false).isMissing(connections: 0, scripts: 0))
        let log = CallLog()
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.timedOut) }
        )
        service.timings = { id in
            log.append("timings \(id)")
            return WorkspaceBuildTimings()
        }
        let model = BuildTimingsModel(service: service, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        model.follow(build, isLatest: false)
        await until { model.timeline != nil }
        model.stop()
        #expect(!model.settled)

        model.follow(build, isLatest: false)
        await until { log.calls.count == 2 }
        #expect(log.calls == ["timings \(build.id)", "timings \(build.id)"])
        #expect(model.timeline != nil)
        model.stop()
    }

    /// Answers one more script timing at each read, up to `limit`.
    private func timingsModel(connections: Int, scriptLimit: Int = .max, log: CallLog) -> BuildTimingsModel {
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.timedOut) }
        )
        service.timings = { id in
            log.append(id)
            let scripts = min(log.calls.count - 1, scriptLimit)
            return try TimingFixture.timings(
                provisioner: [TimingFixture.provisioner("init", "x", 0, 1)],
                scripts: (0..<scripts).map { TimingFixture.script("a-1", "s\($0)", 2, 3) },
                connections: (0..<connections).map { TimingFixture.connection("a-\($0)", "main", 1, 2) }
            )
        }
        return BuildTimingsModel(service: service, sleep: { _ in await Task.yield() })
    }

    /// The first agent alone, with `scripts` finished ones.
    private func oneAgentBuild(lifecycle: WorkspaceAgentLifecycle, scripts: Int) throws -> WorkspaceBuild {
        var build = try finished()
        let resource = try #require(build.resources.firstIndex { !($0.agents ?? []).isEmpty })
        build.resources = [build.resources[resource]]
        var agent = try #require(build.resources[0].agents?.first)
        agent.lifecycleState = lifecycle
        agent.firstConnectedAt = Timestamp(date: referenceNow)
        var script = try #require(agent.scripts.first)
        script.status = .ok
        agent.scripts = Array(repeating: script, count: scripts)
        build.resources[0].agents = [agent]
        return build
    }

    @Test("Timings are read while an agent starts, without the limit, and then until all are there")
    func timingsReadWhileStarting() async throws {
        let log = CallLog()
        let model = timingsModel(connections: 1, scriptLimit: 1, log: log)
        model.follow(try oneAgentBuild(lifecycle: .starting, scripts: 0), isLatest: true)
        await until { log.calls.count > BuildTimingsModel.maxPolls + 5 }
        #expect(!model.settled)
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 1), isLatest: true)
        await until { model.settled }

        // An older build's agent cannot be starting any more.
        let old = timingsModel(connections: 1, log: CallLog())
        old.follow(try oneAgentBuild(lifecycle: .starting, scripts: 0), isLatest: false)
        await until { old.settled }
    }

    @Test("A timing that never comes ends the reads after a minute")
    func lostTimingEndsTheReads() async throws {
        let log = CallLog()
        let model = timingsModel(connections: 1, scriptLimit: 1, log: log)
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 2), isLatest: true)
        await until { model.settled }
        #expect(log.calls.count == BuildTimingsModel.maxPolls)
    }

    @Test("A script that finishes later is read once more, and nothing is read without news")
    func laterScriptReadsOnceMore() async throws {
        let log = CallLog()
        let model = timingsModel(connections: 1, log: log)
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 0), isLatest: true)
        await until { model.settled }
        #expect(log.calls.count == 1)
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 1), isLatest: true)
        #expect(model.settled)
        await until { log.calls.count == 2 && model.timeline?.scriptCount == 1 }
        try await Task.sleep(for: .milliseconds(20))
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 1), isLatest: true)
        model.follow(try oneAgentBuild(lifecycle: .ready, scripts: 0), isLatest: true)
        try await Task.sleep(for: .milliseconds(20))
        #expect(log.calls.count == 2)
    }

    @Test("The running latest build streams, then reads its log once it finished")
    func runningBuildStreams() async throws {
        var workspace = try Fixture.workspace()
        var build = try finished()
        build.job.status = .running
        build.job.completedAt = nil
        workspace.latestBuild = build
        let h = try harness(build, latest: workspace)
        h.model.start()
        await until { h.log.calls.contains("watch \(build.id)") }
        #expect(h.model.stats().first { $0.label == "Duration" }?.value == "In progress")
        #expect(!h.log.calls.contains("timings \(build.id)"))

        workspace.latestBuild.job.status = .succeeded
        workspace.latestBuild.job.completedAt = Timestamp(date: referenceNow.addingTimeInterval(5))
        h.cache.setData(h.key, as: Workspace.self) { _ in workspace }
        await until { h.log.calls.contains("logs \(build.id)") && h.log.calls.contains("timings \(build.id)") }
        #expect(h.model.stats().first { $0.label == "Duration" }?.value == "5 seconds")
        h.model.stop()
    }

    @Test("Parameters follow the version's order and hide what it masks or does not know", arguments: [true, false])
    func parameters(evaluates: Bool) async throws {
        let build = try finished()
        let h = try harness(build) { service in
            service.buildParameters = { _ in
                [("region", "eu"), ("token", "secret"), ("gone", "1")].map { WorkspaceBuildParameter(name: $0.0, value: $0.1) }
            }
            service.evaluateParameters = { version, owner, values in
                guard evaluates, version == build.templateVersionID, owner == build.workspaceOwnerID, values.count == 3 else {
                    throw URLError(.timedOut)
                }
                return DynamicParametersResponse(id: 0, parameters: [
                    PreviewParameter(name: "token", ephemeral: false, order: 2, styling: PreviewParameterStyling(maskInput: true)),
                    PreviewParameter(
                        name: "region", displayName: "Region", ephemeral: false,
                        options: [PreviewParameterOption(name: "Frankfurt", value: NullHCLString(value: "eu", valid: true))], order: 1
                    ),
                ])
            }
        }
        h.model.start()
        await until { !h.model.parameters.isEmpty }
        #expect(h.model.parameters.map(\.title) == (evaluates ? ["Region", "token", "gone"] : ["region", "token", "gone"]))
        #expect(h.model.parameters.map(\.value) == (evaluates ? ["Frankfurt", nil, nil] : [nil, nil, nil]))
        h.model.stop()
    }

    @Test("Parameters that fail to load can be retried")
    func parametersRetry() async throws {
        let calls = CallLog()
        let h = try harness(try finished()) { service in
            service.buildParameters = { id in
                calls.append(id)
                if calls.calls.count == 1 { throw URLError(.timedOut) }
                return [WorkspaceBuildParameter(name: "region", value: "eu")]
            }
        }
        h.model.start()
        await until { h.model.parametersFailed }
        h.model.loadParameters()
        await until { !h.model.parameters.isEmpty }
        #expect(!h.model.parametersFailed)
        h.model.stop()
    }

    @Test("A failed delete suggests deleting without destroying resources")
    func failedDeleteShowsOrphanHint() throws {
        let failed = try finished(.delete, job: .failed)
        #expect(try harness(failed).model.orphanCommand == "coder rm \(failed.workspaceOwnerName)/\(failed.workspaceName) --orphan")
        #expect(try harness(try finished(.delete)).model.orphanCommand == nil)
        #expect(try harness(try finished(.start, job: .failed)).model.orphanCommand == nil)
    }

    @Test("A build whose logs overflowed warns")
    func overflowedLogsWarn() throws {
        var build = try finished()
        #expect(try harness(build).model.logsOverflowed == false)
        build.job.logsOverflowed = true
        #expect(try harness(build).model.logsOverflowed)
    }
}
