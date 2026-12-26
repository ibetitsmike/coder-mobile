import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

/// Timings `t` seconds after a fixed start, as the server sends them.
enum TimingFixture {
    static let base = Date(timeIntervalSince1970: 1_795_000_000)
    static let zero = "0001-01-01T00:00:00Z"

    static func at(_ seconds: Double) -> String { Timestamp(date: base.addingTimeInterval(seconds)).rawValue }

    static func provisioner(_ stage: String, _ resource: String, _ start: Double, _ end: Double, action: String = "create", startedAt: String? = nil) -> [String: Any] {
        [
            "job_id": "job-1", "started_at": startedAt ?? at(start), "ended_at": at(end), "stage": stage,
            "source": "docker", "action": action, "resource": resource,
        ]
    }

    static func connection(_ agentID: String, _ name: String, _ start: Double, _ end: Double) -> [String: Any] {
        [
            "started_at": at(start), "ended_at": at(end), "stage": "connect",
            "workspace_agent_id": agentID, "workspace_agent_name": name,
        ]
    }

    static func script(_ agentID: String, _ name: String, _ start: Double, _ end: Double, status: String = "ok", exitCode: Int = 0) -> [String: Any] {
        [
            "started_at": at(start), "ended_at": at(end), "exit_code": exitCode, "stage": "start", "status": status,
            "display_name": name, "workspace_agent_id": agentID, "workspace_agent_name": agentID,
        ]
    }

    static func timings(provisioner: [[String: Any]] = [], scripts: [[String: Any]] = [], connections: [[String: Any]] = []) throws -> WorkspaceBuildTimings {
        try decodeJSON(WorkspaceBuildTimings.self, [
            "provisioner_timings": provisioner, "agent_script_timings": scripts, "agent_connection_timings": connections,
        ])
    }

    /// One agent, a full provisioning run and two scripts.
    static func full() throws -> WorkspaceBuildTimings {
        try timings(
            provisioner: [
                provisioner("init", "coder_stage_init", 0, 2),
                provisioner("plan", "coder_stage_plan", 2, 5),
                provisioner("plan", "docker_image.main", 2, 4, action: "read"),
                provisioner("apply", "coder_stage_apply", 5, 9),
                provisioner("apply", "docker_container.workspace", 5, 9),
                provisioner("apply", "docker_volume.home", 5, 6),
                provisioner("apply", "coder_agent.main", 5, 5.5),
                provisioner("apply", "data.coder_workspace.me", 5, 5.2),
                provisioner("apply", "module.coder-login.coder_script.x", 5, 5.1),
                provisioner("graph", "coder_stage_graph", 9, 10),
            ],
            scripts: [
                script("a-1", "Install tools", 12, 15),
                script("a-1", "Clone repo", 11, 20, status: "exit_failure", exitCode: 2),
            ],
            connections: [connection("a-1", "main", 10, 11)]
        )
    }
}

@Suite("Build timeline")
struct BuildTimelineTests {
    @Test("Provisioning stages come first, then connect and startup scripts for each agent once")
    func stagesPerAgent() throws {
        let timings = try TimingFixture.timings(
            provisioner: [TimingFixture.provisioner("init", "coder_stage_init", 0, 1)],
            connections: [
                TimingFixture.connection("a-1", "main", 1, 2),
                TimingFixture.connection("a-1", "main", 1, 3),
                TimingFixture.connection("a-2", "sidecar", 1, 2),
            ]
        )
        let timeline = BuildTimeline(timings)
        #expect(timeline.stages.map(\.id) == [
            "provisioning:init", "provisioning:plan", "provisioning:apply", "provisioning:graph",
            "agent:a-1:connect", "agent:a-1:start", "agent:a-2:connect", "agent:a-2:start",
        ])
        #expect(timeline.sections.map(\.section.label) == ["provisioning", "agent (main)", "agent (sidecar)"])
        #expect(timeline.stages.map(\.label).prefix(6) == ["init", "plan", "apply", "graph", "connect", "run startup scripts"])
        #expect(timeline.stages[1].range == nil)
    }

    @Test("A stage spans its earliest start to its latest end; the total spans every timing")
    func stageRangeIsUnion() throws {
        let timeline = BuildTimeline(try TimingFixture.full())
        let apply = try #require(timeline.stages.first { $0.name == .apply })
        #expect(apply.range == TimeRange(start: TimingFixture.base.addingTimeInterval(5), end: TimingFixture.base.addingTimeInterval(9)))
        #expect(timeline.total?.duration == 20)
        #expect(timeline.totalText == "20s")
        #expect(timeline.chartRange?.duration == 20)
    }

    @Test("A zero start is skipped; a stage with only zero starts is an instant at its end")
    func zeroStartIsInstant() throws {
        let timings = try TimingFixture.timings(
            provisioner: [
                TimingFixture.provisioner("init", "coder_stage_init", 0, 4, startedAt: TimingFixture.zero),
                TimingFixture.provisioner("plan", "a", 0, 6, startedAt: TimingFixture.zero),
                TimingFixture.provisioner("plan", "b", 2, 5),
            ],
            connections: [TimingFixture.connection("a-1", "main", 6, 7)]
        )
        let timeline = BuildTimeline(timings)
        let initStage = try #require(timeline.stages.first { $0.name == .initialize })
        #expect(initStage.range?.duration == 0)
        #expect(initStage.durationText == nil)
        let plan = try #require(timeline.stages.first { $0.name == .plan })
        #expect(plan.range == TimeRange(start: TimingFixture.base.addingTimeInterval(2), end: TimingFixture.base.addingTimeInterval(6)))
    }

    @Test("Coder's own resources are hidden from the drill-down and its count; the stage boundary stays as the total")
    func hidesCoderResourcesAndBoundaries() throws {
        let timeline = BuildTimeline(try TimingFixture.full())
        let apply = try #require(timeline.stages.first { $0.name == .apply })
        #expect(apply.visibleResources == 2)
        #expect(apply.drillsDown)
        let resources = timeline.resources(apply)
        #expect(resources.rows.map(\.label) == ["total stage duration", "docker_container.workspace", "docker_volume.home"])
        #expect(resources.rows.map(\.tone) == [.success, .success, .success])
        #expect(resources.range?.duration == 4)
        let plan = try #require(timeline.stages.first { $0.name == .plan })
        #expect(plan.visibleResources == 1)
        #expect(!plan.drillsDown)
        let connect = try #require(timeline.stages.first { $0.name == .connect })
        #expect(!connect.drillsDown)
    }

    @Test("A script reported twice keeps its latest run, in start order")
    func duplicateScriptTimingsKeepLatest() throws {
        let timings = try TimingFixture.timings(
            provisioner: [TimingFixture.provisioner("init", "x", 0, 1)],
            scripts: [
                TimingFixture.script("a-1", "Install", 2, 3, status: "exit_failure", exitCode: 1),
                TimingFixture.script("a-1", "Clone", 4, 5),
                TimingFixture.script("a-1", "Install", 6, 8),
            ],
            connections: [TimingFixture.connection("a-1", "main", 1, 2)]
        )
        let timeline = BuildTimeline(timings)
        let start = try #require(timeline.stages.first { $0.name == .start })
        let rows = timeline.scripts(start).rows
        #expect(rows.map(\.name) == ["Clone", "Install"])
        #expect(rows.map(\.status) == [.ok, .ok])
        #expect(!start.failed)
        #expect(start.visibleResources == 2)
    }

    @Test("The shared cases drop other stages and say when to read again")
    func sharedCases() throws {
        let url = Fixture.sharedRoot.appending(path: "fixtures/contracts/build-timings.json")
        let shared = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for item in try #require(shared["timelines"] as? [[String: Any]]) {
            let name = Comment(rawValue: item["name"] as? String ?? "")
            let timeline = BuildTimeline(try decodeJSON(WorkspaceBuildTimings.self, try #require(item["timings"])))
            #expect(timeline.total.map { $0.duration * 1000 } == item["total_ms"] as? Double, name)
            #expect(timeline.total == timeline.chartRange, name)
            let start = try #require(timeline.stages.first { $0.name == .start })
            #expect(timeline.scripts(start).rows.map(\.name) == item["scripts"] as? [String], name)
            #expect(start.failed == item["failed"] as? Bool, name)
        }

        struct Read: Decodable {
            struct Agent: Decodable {
                struct Script: Decodable { var status: WorkspaceAgentScriptStatus? }
                var lifecycle_state: WorkspaceAgentLifecycle
                var first_connected_at: Timestamp?
                var scripts: [Script]
            }
            var name: String, agents: [Agent], connections: Int, scripts: Int, again: Bool
        }
        let resources = try Fixture.workspace().latestBuild.resources
        let captured = try #require(resources.flatMap { $0.agents ?? [] }.first { !$0.scripts.isEmpty })
        for read in try decodeJSON([Read].self, try #require(shared["reads"])) {
            let agents = read.agents.map { item in
                var agent = captured
                agent.lifecycleState = item.lifecycle_state
                agent.firstConnectedAt = item.first_connected_at
                agent.scripts = item.scripts.map {
                    var script = captured.scripts[0]
                    script.status = $0.status
                    return script
                }
                return agent
            }
            let expected = ExpectedTimings(agents: agents, isLatest: true)
            let again = expected.isStarting || expected.isMissing(connections: read.connections, scripts: read.scripts)
            #expect(again == read.again, Comment(rawValue: read.name))
        }
    }

    @Test("An exit failure marks the startup stage; each status reads the web's legend and tooltip")
    func failedScriptMarksStage() throws {
        let timeline = BuildTimeline(try TimingFixture.full())
        let start = try #require(timeline.stages.first { $0.name == .start })
        #expect(start.failed)
        #expect(start.drillsDown)
        let rows = timeline.scripts(start).rows
        #expect(rows.map(\.name) == ["Clone repo", "Install tools"])
        #expect(rows[0].statusLabel == "failure")
        #expect(rows[0].tone == .failure)
        #expect(rows[0].detail == "Script exited with code 2")
        #expect(rows[1].statusLabel == "success")
        let timedOut = try decodeJSON(AgentScriptTiming.self, TimingFixture.script("a", "x", 0, 1, status: "timed_out", exitCode: 255))
        let instant = Date.now
        let row = BuildTimeline.ScriptRow(id: 0, name: "x", status: timedOut.status, exitCode: timedOut.exitCode, range: TimeRange(start: instant, end: instant))
        #expect(row.detail == "Script timed out.")
        #expect(row.tone == .warning)
    }

    @Test("The timeline waits for provisioner and connection timings; scripts may be empty")
    func loadingUntilProvisionerAndConnection() throws {
        #expect(BuildTimeline(WorkspaceBuildTimings()).isLoading)
        #expect(BuildTimeline(try TimingFixture.timings(provisioner: [TimingFixture.provisioner("init", "x", 0, 1)])).isLoading)
        #expect(BuildTimeline(try TimingFixture.timings(connections: [TimingFixture.connection("a", "main", 0, 1)])).isLoading)
        let ready = BuildTimeline(try TimingFixture.timings(
            provisioner: [TimingFixture.provisioner("init", "x", 0, 1)],
            connections: [TimingFixture.connection("a", "main", 1, 2)]
        ))
        #expect(!ready.isLoading)
    }

    @Test("Durations use the largest unit that fits with the web's fraction digits")
    func formatTimeUnits() {
        let en = Locale(identifier: "en_US")
        #expect(formatTimingDuration(450.256, locale: en) == "450.26ms")
        #expect(formatTimingDuration(1500, locale: en) == "1.5s")
        #expect(formatTimingDuration(12_345, locale: en) == "12.35s")
        #expect(formatTimingDuration(150_000, locale: en) == "2.5m")
        #expect(formatTimingDuration(5_400_000, locale: en) == "2h")
        #expect(formatTimingDuration(3 * 86_400_000, locale: en) == "3d")
        #expect(formatTimingDuration(14 * 86_400_000, locale: en) == "2w")
        #expect(formatTimingDuration(400 * 86_400_000, locale: en) == "1y")
        #expect(formatTimingDuration(1500, locale: Locale(identifier: "de_DE")) == "1,5s")
    }

    @Test("A bar's offset and width are fractions of the total")
    func barOffsetsWithinTotal() {
        let base = TimingFixture.base
        let total = TimeRange(start: base, end: base.addingTimeInterval(20))
        let bar = TimeRange(start: base.addingTimeInterval(5), end: base.addingTimeInterval(10)).bar(in: total)
        #expect(bar.offset == 0.25)
        #expect(bar.width == 0.25)
        let whole = total.bar(in: total)
        #expect(whole.offset == 0 && whole.width == 1)
    }

    @Test("An open stage or an empty total never draws past the track or with a negative or NaN width")
    func openStageClampsToRange() {
        let base = TimingFixture.base
        let total = TimeRange(start: base, end: base.addingTimeInterval(10))
        let zeroEnd = Date(timeIntervalSince1970: -62_135_596_800)
        let open = TimeRange(start: base.addingTimeInterval(4), end: zeroEnd).bar(in: total)
        #expect(open.offset == 0.4)
        #expect(open.width == 0)
        let overrun = TimeRange(start: base.addingTimeInterval(8), end: base.addingTimeInterval(30)).bar(in: total)
        #expect(overrun.offset == 0.8)
        #expect(abs(overrun.width - 0.2) < 1e-9)
        let before = TimeRange(start: base.addingTimeInterval(-5), end: base.addingTimeInterval(2)).bar(in: total)
        #expect(before.offset == 0)
        let empty = TimeRange(start: base, end: base)
        let instant = TimeRange(start: base, end: base).bar(in: empty)
        #expect(instant.offset == 0 && instant.width == 0)
        #expect(TimeRange.merge([]) == nil)
        let stage = BuildTimeline.Stage(name: .apply, section: .provisioning, range: TimeRange(start: base.addingTimeInterval(4), end: zeroEnd), visibleResources: 0, failed: false)
        #expect(stage.durationText == nil)
    }

    @Test("A stage reads its label and duration, and says when a script failed")
    func accessibilityLabels() throws {
        let timeline = BuildTimeline(try TimingFixture.full())
        let apply = try #require(timeline.stages.first { $0.name == .apply })
        #expect(apply.accessibilityLabel == "apply, 4s")
        let start = try #require(timeline.stages.first { $0.name == .start })
        #expect(start.accessibilityLabel == "run startup scripts, 9s, failed")
        let empty = BuildTimeline.Stage(name: .plan, section: .provisioning, range: nil, visibleResources: 0, failed: false)
        #expect(empty.accessibilityLabel == "plan")
        // One clock read: two can differ under load, and a later end makes
        // the range valid ("plan, 0ms").
        let instant = Date.now
        let invalid = BuildTimeline.Stage(name: .plan, section: .provisioning, range: TimeRange(start: instant, end: instant), visibleResources: 0, failed: false)
        #expect(invalid.accessibilityLabel == "plan, Invalid")
    }
}
