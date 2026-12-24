#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import WorkspacesFeature

/// coder-dev-jordan's build history and timelines: 42 builds behind
/// "Show more builds", and what the detail screen opens once loaded.
@MainActor
struct HarnessBuilds {
    enum Opens {
        case nothing
        case history
        /// The history after "Show more builds".
        case more
        /// Build #N, pushed from the history.
        case build(Int)
        /// The detail's timeline, expanded.
        case timeline
        /// The provisioning apply stage's resources.
        case stage
        /// The agent's startup scripts.
        case scripts
    }

    var opens: Opens
    /// The second page fails once.
    var failingPage = false
    /// The first page never answers.
    var slow = false
    /// The latest build is still running.
    var runningLatest = false

    nonisolated static let latestNumber = 42

    func apply(to service: inout WorkspacesService) {
        let workspace = service.workspace
        let workspaces = service.workspaces
        let running = runningLatest
        let workspaceID = WorkspacesHarness.coderDevWorkspaceID
        let edit: @Sendable (Workspace) -> Workspace = { value in
            guard value.id == workspaceID else { return value }
            var value = value
            value.latestBuild.buildNumber = Self.latestNumber
            if running {
                value.latestBuild.status = .starting
                value.latestBuild.job.status = .running
                value.latestBuild.job.completedAt = nil
                value.latestBuild.createdAt = Timestamp(date: .now.addingTimeInterval(-40))
                value.latestBuild.job.startedAt = Timestamp(date: .now.addingTimeInterval(-38))
            }
            return value
        }
        service.workspace = { owner, name in edit(try await workspace(owner, name)) }
        service.workspaces = { q, limit, offset in
            var page = try await workspaces(q, limit, offset)
            page.workspaces = page.workspaces.map(edit)
            return page
        }
        let failing = LockedValue(failingPage)
        let slow = slow
        service.builds = { id, limit, offset in
            if slow { try await Task.sleep(for: .seconds(3600)) }
            try await Task.sleep(for: .milliseconds(offset > 0 ? 700 : 250))
            if offset > 0, failing.value {
                failing.withLock { $0 = false }
                throw URLError(.notConnectedToInternet)
            }
            let latest = edit(try await workspace("jordan", "coder-dev-jordan")).latestBuild
            guard id == latest.workspaceID else { return [] }
            return await Array(Self.history(latest: latest).dropFirst(offset).prefix(limit))
        }
        service.buildParameters = { _ in
            [("region", "eu"), ("token", "secret"), ("retired", "1")].map { WorkspaceBuildParameter(name: $0.0, value: $0.1) }
        }
        service.evaluateParameters = { _, _, _ in
            DynamicParametersResponse(id: 0, parameters: [
                PreviewParameter(name: "token", displayName: "API token", ephemeral: false, order: 2, styling: PreviewParameterStyling(maskInput: true)),
                PreviewParameter(
                    name: "region", displayName: "Region", ephemeral: false,
                    options: [PreviewParameterOption(name: "Frankfurt", value: NullHCLString(value: "eu", valid: true))], order: 1
                ),
            ])
        }
        service.timings = { id in
            let latest = edit(try await workspace("jordan", "coder-dev-jordan")).latestBuild
            guard let build = await Self.history(latest: latest).first(where: { $0.id == id }) else { return WorkspaceBuildTimings() }
            return await Self.timings(for: build)
        }
    }

    /// Waits for the detail to load, then opens `opens`.
    func open(_ model: WorkspaceDetailModel) async {
        for _ in 0..<50 where model.workspace == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(0.6))
        switch opens {
        case .nothing:
            return
        case .timeline, .stage, .scripts:
            for _ in 0..<50 where model.timings.timeline?.isLoading != false { try? await Task.sleep(for: .milliseconds(100)) }
            model.timings.isExpanded = true
            guard let stages = model.timings.timeline?.stages else { return }
            try? await Task.sleep(for: .seconds(0.4))
            if case .stage = opens { model.timings.selectedStage = stages.first { $0.name == .apply && $0.section == .provisioning } }
            if case .scripts = opens { model.timings.selectedStage = stages.first { $0.name == .start } }
        case .history, .more, .build:
            model.showBuildHistory()
            guard let history = model.buildHistory else { return }
            for _ in 0..<50 where history.builds == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(0.5))
            if case .more = opens { history.showMore() }
            if case .build(let number) = opens, let build = history.builds?.first(where: { $0.buildNumber == number }) {
                history.open(build)
            }
        }
    }

    /// Who built what, newest first: the live latest build, then older
    /// starts and stops seven hours apart with a failed start and a
    /// failed delete among them.
    static func history(latest: WorkspaceBuild) -> [WorkspaceBuild] {
        let patterns: [(WorkspaceTransition, BuildReason, String)] = [
            (.stop, .autostop, "jordan"),
            (.start, .autostart, "jordan"),
            (.start, .dashboard, "jordan"),
            (.delete, .cli, "alex"),
            (.stop, .dashboard, "jordan"),
            (.start, .sshConnection, "jordan"),
            (.stop, .initiator, "alex"),
            (.start, .vscodeConnection, "jordan"),
        ]
        let base = latest.createdAt.date
        return [latest] + (1..<latestNumber).reversed().map { number in
            let age = latestNumber - number
            let (transition, reason, initiator) = patterns[(age - 1) % patterns.count]
            var build = latest
            build.id = String(format: "6f1c2a0e-0000-4000-8000-%012d", 7000 + number)
            build.buildNumber = number
            build.transition = transition
            build.reason = reason
            build.initiatorName = initiator
            let created = base.addingTimeInterval(-Double(age) * 7 * 3600)
            build.createdAt = Timestamp(date: created)
            build.updatedAt = Timestamp(date: created.addingTimeInterval(80))
            build.job.id = String(format: "6f1c2a0e-0000-4000-8000-%012d", 8000 + number)
            build.job.createdAt = Timestamp(date: created)
            build.job.startedAt = Timestamp(date: created.addingTimeInterval(2))
            build.job.completedAt = Timestamp(date: created.addingTimeInterval(transition == .start ? 78 : 21))
            build.job.status = .succeeded
            build.job.error = nil
            build.deadline = nil
            build.status = transition == .stop ? .stopped : .running
            if transition != .start {
                build.resources = build.resources.map { resource in
                    var resource = resource
                    resource.agents = []
                    return resource
                }
            }
            // A start that failed on the template and a delete that failed
            // on the Terraform state.
            if age == 3 || age == 4 {
                build.job.status = .failed
                build.job.error = transition == .delete
                    ? "terraform destroy: Error: error deleting volume: volume in use"
                    : "terraform apply: Error: unable to pull image codercom/enterprise-base:ubuntu"
                build.status = .failed
            }
            return build
        }
    }

    /// The timings a build reports: the provisioning stages with their
    /// resources, then the agent connecting and each startup script, which
    /// keeps the status the agent reported.
    static func timings(for build: WorkspaceBuild) -> WorkspaceBuildTimings {
        guard let started = build.job.startedAt?.date, build.job.completedAt != nil else { return WorkspaceBuildTimings() }
        func at(_ seconds: Double) -> String { AgentsHarness.stamp(started.addingTimeInterval(seconds)) }
        let job = build.job.id
        func provisioner(_ stage: String, _ resource: String, _ start: Double, _ end: Double, action: String = "create", source: String = "docker") -> [String: Any] {
            ["job_id": job, "started_at": at(start), "ended_at": at(end), "stage": stage, "source": source, "action": action, "resource": resource]
        }
        let starting = build.transition == .start
        var rows = [
            provisioner("init", "coder_stage_init", 0, 4.2, action: "", source: ""),
            provisioner("plan", "coder_stage_plan", 4.2, 11.8, action: "", source: ""),
            provisioner("plan", "data.coder_workspace.me", 4.3, 4.4, action: "read", source: "coder"),
            provisioner("plan", "docker_image.main", 4.5, 7.1, action: "read"),
            provisioner("graph", "coder_stage_graph", 11.8, 12.6, action: "", source: ""),
            provisioner("apply", "coder_stage_apply", 12.6, starting ? 58 : 19, action: "", source: ""),
        ]
        if starting {
            rows += [
                provisioner("apply", "coder_agent.main", 12.7, 12.8, source: "coder"),
                provisioner("apply", "docker_volume.home", 12.7, 13.9),
                provisioner("apply", "docker_image.main", 12.7, 30.2),
                provisioner("apply", "docker_container.workspace", 30.3, 57.6),
                provisioner("apply", "module.code-server.coder_app.code-server", 30.3, 30.4, source: "coder"),
            ]
        } else {
            rows += [provisioner("apply", "docker_container.workspace", 12.7, 18.6, action: "delete")]
        }
        var connections: [[String: Any]] = []
        var scripts: [[String: Any]] = []
        let durations = [12.4, 3.1, 25.8, 6.6, 1.9]
        for agent in build.resources.flatMap({ $0.agents ?? [] }) where starting {
            connections.append([
                "started_at": at(58.4), "ended_at": at(71), "stage": "connect",
                "workspace_agent_id": agent.id, "workspace_agent_name": agent.name,
            ])
            for (index, script) in agent.scripts.filter(\.runOnStart).enumerated() {
                let status = script.status?.rawValue ?? "ok"
                scripts.append([
                    "started_at": at(71 + Double(index) * 0.4), "ended_at": at(71 + Double(index) * 0.4 + durations[index % durations.count]),
                    "exit_code": script.exitCode ?? 0, "stage": "start", "status": status, "display_name": script.displayName,
                    "workspace_agent_id": agent.id, "workspace_agent_name": agent.name,
                ])
            }
        }
        return AgentsHarness.decode(WorkspaceBuildTimings.self, [
            "provisioner_timings": rows, "agent_script_timings": scripts, "agent_connection_timings": connections,
        ])
    }
}
#endif
