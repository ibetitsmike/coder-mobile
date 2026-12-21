#if DEBUG
import CoderModels
import CoderRealtime
import Foundation
import WorkspacesFeature

/// Offline sample workspaces for screens 19 to 23
/// (`handoff/design/html/Workspaces-List.html`, `Workspaces-Detail.html`,
/// `Workspaces-Build.html`), owner "jordan" at "Example Corp".
@MainActor
enum WorkspacesHarness {
    private struct NotFound: Error {}

    private typealias TemplateRef = (id: String, versionID: String, name: String, display: String)

    static let organizationID = "6f1c2a0e-0000-4000-8000-0000000001a0"
    static let coderDevWorkspaceID = "6f1c2a0e-0000-4000-8000-0000000001b1"
    static let docsBuildID = "6f1c2a0e-0000-4000-8000-0000000001d3"
    static let chatID = "6f1c2a0e-0000-4000-8000-000000000002"

    private static let templates: [TemplateRef] = [
        (id: "6f1c2a0e-0000-4000-8000-0000000001a1", versionID: "6f1c2a0e-0000-4000-8000-0000000001c1", name: "coder-dev", display: "Coder dev"),
        (id: "6f1c2a0e-0000-4000-8000-0000000001a2", versionID: "6f1c2a0e-0000-4000-8000-0000000001c2", name: "docs", display: "Docs"),
        (id: "6f1c2a0e-0000-4000-8000-0000000001a3", versionID: "6f1c2a0e-0000-4000-8000-0000000001c3", name: "ml-gpu", display: "ML GPU"),
        (id: "6f1c2a0e-0000-4000-8000-0000000001a4", versionID: "6f1c2a0e-0000-4000-8000-0000000001c4", name: "ubuntu", display: "Ubuntu"),
    ]

    static func service(now: Date) -> WorkspacesService {
        let coderDevWorkspaceID = Self.coderDevWorkspaceID
        let docsBuildID = Self.docsBuildID
        let dicts = sampleWorkspaces(now: now)
        let samples = dicts.map { AgentsHarness.decode(Workspace.self, $0) }
        let statusFilters = ["running", "stopped", "failed", "pending"]
        func page(_ status: String) -> WorkspacesResponse {
            let filtered = status.isEmpty
                ? dicts
                : dicts.filter { (($0["latest_build"] as? [String: Any])?["status"] as? String) == status }
            return AgentsHarness.decode(WorkspacesResponse.self, ["workspaces": filtered, "count": filtered.count])
        }
        let pages: [String: WorkspacesResponse] = [
            "all": page(""),
            "running": page("running"),
            "stopped": page("stopped"),
            "failed": page("failed"),
            "pending": page("pending"),
        ]

        let chat = AgentsHarness.chat(
            2, "Fix flaky provisioner test", status: "running", ago: 10, now: now,
            extra: ["workspace_id": coderDevWorkspaceID, "diff_status": diffStatus(now: now), "diff_statuses": [diffStatus(now: now)]]
        )
        let templateSamples = templates.map { template in
            AgentsHarness.decode(Template.self, [
                "id": template.id,
                "organization_id": organizationID,
                "organization_name": "Example Corp",
                "organization_display_name": "Example Corp",
                "name": template.name,
                "display_name": template.display,
                "icon": "",
                "active_version_id": template.versionID,
                "build_time_stats": [String: Int](),
                "deprecated": false,
                "deprecation_message": "",
                "require_active_version": false,
                "allow_user_cancel_workspace_jobs": false,
            ])
        }
        let docsLogs = logs(docsLogLines(now: now))
        let otherLogs = logs(otherLogLines(now: now))
        let logFrames: [String: [String]] = [
            docsBuildID: frames(docsLogs),
        ]
        let otherFrames = frames(otherLogs)
        let metadata = AgentsHarness.decode([WorkspaceAgentMetadata].self, [
            metadata("CPU", "cpu", value: "34%", now: now),
            metadata("MEMORY", "memory", value: "5.1/16 GB", now: now),
            metadata("DISK", "disk", value: "41/100 GB", now: now),
        ])
        let metadataJSON = "{\"type\":\"data\",\"data\":\(wire(metadata))}"
        let ports = AgentsHarness.decode(WorkspaceAgentListeningPortsResponse.self, [
            "ports": [["process_name": "coderd", "network": "tcp", "port": 3000]],
        ])

        let regions = AgentsHarness.decode(RegionsResponse.self, ["regions": [[
            "id": "6f1c2a0e-0000-4000-8000-0000000001e1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
            "path_app_url": "https://coder.example.com", "wildcard_hostname": "*.apps.coder.example.com",
        ]]])

        // `-CoderWorkspacesPaging`: three full pages of copies, each fetch
        // printed as `WSPAGING offset=<n>`.
        let pageSize = WorkspacesListModel.pageSize
        var pagedPages: [Int: WorkspacesResponse] = [:]
        if ProcessInfo.processInfo.arguments.contains("-CoderWorkspacesPaging") {
            for pageIndex in 0..<3 {
                let copies = (pageIndex * pageSize..<(pageIndex + 1) * pageSize).map { n in
                    var copy = dicts[n % dicts.count]
                    copy["id"] = String(format: "6f1c2a0e-0000-4000-8000-%012d", 5000 + n)
                    copy["name"] = "paged-\(n + 1)"
                    return copy
                }
                pagedPages[pageIndex * pageSize] = AgentsHarness.decode(
                    WorkspacesResponse.self, ["workspaces": copies, "count": 3 * pageSize])
            }
        }
        let pagedResponses = pagedPages
        let startupLogs = agentLogs(now: now, .full)
        var service = WorkspacesService(
            workspaces: { q, _, offset in
                let key = statusFilters.first { q.contains("status:\($0)") } ?? "all"
                if let paged = pagedResponses[offset] {
                    print("WSPAGING offset=\(offset)")
                    fflush(stdout)
                    try await Task.sleep(for: .milliseconds(300))
                    return paged
                }
                guard let page = pages[key] else { return WorkspacesResponse(workspaces: [], count: 0) }
                guard offset == 0 else { return WorkspacesResponse(workspaces: [], count: page.count) }
                return page
            },
            workspace: { owner, name in
                guard let match = samples.first(where: { $0.ownerName == owner && $0.name == name }) else {
                    throw NotFound()
                }
                return match
            },
            chatsByWorkspace: { ids in
                ids.contains(coderDevWorkspaceID) ? [coderDevWorkspaceID: chat.id] : [:]
            },
            chat: { id in
                guard id == chat.id else { throw NotFound() }
                return chat
            },
            permissions: { _ in ["updateWorkspace": true] },
            template: { id in
                guard let match = templateSamples.first(where: { $0.id == id }) else { throw NotFound() }
                return match
            },
            templates: { templateSamples },
            regions: { regions },
            buildLogs: { buildID in
                buildID == docsBuildID ? docsLogs : otherLogs
            },
            watchBuildLogs: { buildID, _ in
                AsyncStream<RealtimeEvent> { continuation in
                    continuation.yield(.open)
                    for frame in logFrames[buildID] ?? otherFrames {
                        continuation.yield(.frame(.text(frame)))
                    }
                }
            },
            agentLogs: { [coderDevAgentID] id in id == coderDevAgentID ? startupLogs : [] },
            watchAgentLogs: watchAgentLogs(now: now, .full),
            watchAgentMetadata: { _ in
                AsyncStream<RealtimeEvent> { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(metadataJSON)))
                }
            },
            listeningPorts: { _ in ports }
        )
        service.builds = { id, _, offset in
            offset == 0 ? samples.filter { $0.id == id }.map(\.latestBuild) : []
        }
        service.timings = { id in
            guard let build = samples.map(\.latestBuild).first(where: { $0.id == id }) else { return WorkspaceBuildTimings() }
            return await HarnessBuilds.timings(for: build)
        }
        return service
    }

    private static func diffStatus(now: Date) -> [String: Any] {
        [
            "chat_id": chatID,
            "url": "https://github.com/coder/coder/pull/18402",
            "pull_request_state": "open",
            "pull_request_title": "",
            "pull_request_draft": false,
            "changes_requested": false,
            "additions": 42,
            "deletions": 7,
            "changed_files": 3,
            "refreshed_at": AgentsHarness.stamp(now),
            "stale_at": AgentsHarness.stamp(now),
        ]
    }

    static func sampleWorkspaces(now: Date) -> [[String: Any]] {
        let coderDev = templates[0]
        let docs = templates[1]
        let gpu = templates[2]
        let ubuntu = templates[3]
        let sevenPM = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: now) ?? now
        let deadline = sevenPM > now ? sevenPM : now.addingTimeInterval(2 * 3600 + 14 * 60)

        func job(
            _ n: Int, _ name: String, _ template: TemplateRef, status: String,
            created: Date, started: Date?, completed: Date? = nil, error: String? = nil,
            transition: String
        ) -> [String: Any] {
            var object: [String: Any] = [
                "id": id("e", n),
                "created_at": AgentsHarness.stamp(created),
                "started_at": started.map { AgentsHarness.stamp($0) } ?? NSNull(),
                "completed_at": completed.map { AgentsHarness.stamp($0) } ?? NSNull(),
                "status": status,
                "worker_id": NSNull(),
                "file_id": id("f", 0),
                "tags": ["owner": "jordan", "scope": "organization"],
                "queue_position": 0,
                "queue_size": 0,
                "organization_id": organizationID,
                "initiator_id": AgentsHarness.userID,
                "input": ["workspace_build_id": id("d", n)],
                "type": "workspace_build",
                "metadata": [
                    "template_version_name": "main",
                    "template_id": template.id,
                    "template_name": template.name,
                    "template_display_name": template.display,
                    "template_icon": "",
                    "workspace_id": id("b", n),
                    "workspace_name": name,
                    "workspace_build_transition": transition,
                ],
                "logs_overflowed": false,
            ]
            if let error { object["error"] = error }
            return object
        }

        func build(
            _ n: Int, _ name: String, _ template: TemplateRef, status: String,
            transition: String, job: [String: Any], deadline: Date? = nil,
            resources: [[String: Any]] = []
        ) -> [String: Any] {
            [
                "id": id("d", n),
                "created_at": job["created_at"] ?? AgentsHarness.stamp(now),
                "updated_at": AgentsHarness.stamp(now),
                "workspace_id": id("b", n),
                "workspace_name": name,
                "workspace_owner_id": AgentsHarness.userID,
                "workspace_owner_name": "jordan",
                "template_version_id": template.versionID,
                "template_version_name": "main",
                "build_number": n,
                "transition": transition,
                "initiator_id": AgentsHarness.userID,
                "initiator_name": "jordan",
                "job": job,
                "reason": "cli",
                "resources": resources,
                "deadline": deadline.map { AgentsHarness.stamp($0) } ?? NSNull(),
                "max_deadline": NSNull(),
                "status": status,
                "daily_cost": 0,
                "matched_provisioners": ["count": 0, "available": 0, "most_recently_seen": NSNull()],
                "has_external_agent": false,
            ]
        }

        func resource(
            _ resourceID: String, job n: Int, type: String, name: String,
            transition: String, agents: [[String: Any]] = []
        ) -> [String: Any] {
            [
                "id": resourceID,
                "created_at": AgentsHarness.stamp(now),
                "job_id": id("e", n),
                "workspace_transition": transition,
                "type": type,
                "name": name,
                "hide": false,
                "icon": "",
                "agents": agents,
                "daily_cost": 0,
            ]
        }

        func agent(_ n: Int, resource resourceID: String, connected: Bool, lifecycle: String, app: [String: Any]? = nil, startup: Bool = false) -> [String: Any] {
            let sources = startup ? startupSources.map { source in
                [
                    "workspace_agent_id": id("g", n),
                    "id": source.id,
                    "created_at": AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)),
                    "display_name": source.name,
                    "icon": "",
                ]
            } : []
            let scripts = startup ? startupSources.map { source in
                [
                    "id": source.id.replacingOccurrences(of: "01i", with: "01j"),
                    "log_source_id": source.id,
                    "log_path": "",
                    "script": "",
                    "cron": "",
                    "run_on_start": true,
                    "run_on_stop": false,
                    "start_blocks_login": false,
                    "timeout": 0,
                    "display_name": source.name,
                    "resource_address": "",
                    "exit_code": 0,
                    "status": "ok",
                ] as [String: Any]
            } : []
            return [
                "id": id("g", n),
                "created_at": AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)),
                "updated_at": AgentsHarness.stamp(now),
                "first_connected_at": AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)),
                "last_connected_at": connected ? AgentsHarness.stamp(now) : AgentsHarness.stamp(now.addingTimeInterval(-3600)),
                "disconnected_at": connected ? NSNull() : AgentsHarness.stamp(now.addingTimeInterval(-3600)),
                "started_at": connected ? AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)) : NSNull(),
                "ready_at": connected ? AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)) : NSNull(),
                "status": connected ? "connected" : "disconnected",
                "lifecycle_state": lifecycle,
                "name": "main",
                "resource_id": resourceID,
                "architecture": "arm64",
                "environment_variables": [String: String](),
                "operating_system": "linux",
                "logs_length": startup ? 20 : 0,
                "logs_overflowed": false,
                "version": "v2.39.1",
                "api_version": "2.39",
                "apps": app.map { [$0] } ?? [Any](),
                "connection_timeout_seconds": 120,
                "troubleshooting_url": "",
                "subsystems": [String](),
                "health": ["healthy": true],
                "display_apps": ["vscode", "web_terminal", "port_forwarding_helper"],
                "log_sources": sources,
                "scripts": scripts,
                "startup_script_behavior": "non-blocking",
            ]
        }

        func codeServerApp() -> [String: Any] {
            [
                "id": id("h", 1),
                "url": "http://localhost:13337",
                "external": false,
                "slug": "code-server",
                "display_name": "VS Code in browser",
                "icon": "",
                "subdomain": false,
                "sharing_level": "owner",
                "health": "healthy",
                "hidden": false,
                "open_in": "tab",
                "statuses": [Any](),
            ]
        }

        func workspace(
            _ n: Int, _ name: String, _ template: TemplateRef, build: [String: Any],
            lastUsed: Date, dormant: Date? = nil, outdated: Bool = false
        ) -> [String: Any] {
            [
                "id": id("b", n),
                "created_at": AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 30)),
                "updated_at": AgentsHarness.stamp(now),
                "owner_id": AgentsHarness.userID,
                "owner_name": "jordan",
                "owner_avatar_url": "",
                "organization_id": organizationID,
                "organization_name": "Example Corp",
                "template_id": template.id,
                "template_name": template.name,
                "template_display_name": template.display,
                "template_icon": "",
                "template_allow_user_cancel_workspace_jobs": true,
                "template_active_version_id": template.versionID,
                "template_require_active_version": false,
                "template_use_classic_parameter_flow": false,
                "latest_build": build,
                "outdated": outdated,
                "name": name,
                "last_used_at": AgentsHarness.stamp(lastUsed),
                "deleting_at": NSNull(),
                "dormant_at": dormant.map { AgentsHarness.stamp($0) } ?? NSNull(),
                "health": ["healthy": true, "failing_agents": [String]()],
                "automatic_updates": "never",
                "allow_renames": false,
                "favorite": false,
                "next_start_at": NSNull(),
                "is_prebuild": false,
            ]
        }

        return [
            workspace(1, "coder-dev-jordan", coderDev,
                build: build(1, "coder-dev-jordan", coderDev, status: "running", transition: "start",
                    job: job(1, "coder-dev-jordan", coderDev, status: "succeeded",
                        created: now.addingTimeInterval(-86_400 * 3 + 2),
                        started: now.addingTimeInterval(-86_400 * 3),
                        completed: now.addingTimeInterval(-86_400 * 3 + 90),
                        transition: "start"),
                    deadline: deadline,
                    resources: [
                        resource(id("f", 1), job: 1, type: "docker_container", name: "workspace", transition: "start",
                            agents: [agent(1, resource: id("f", 1), connected: true, lifecycle: "ready", app: codeServerApp(), startup: true)]),
                        resource(id("f", 11), job: 1, type: "docker_volume", name: "home", transition: "start"),
                    ]), lastUsed: now),
            workspace(2, "quota-api", coderDev,
                build: build(2, "quota-api", coderDev, status: "running", transition: "start",
                    job: job(2, "quota-api", coderDev, status: "succeeded",
                        created: now.addingTimeInterval(-4 * 3600 + 2),
                        started: now.addingTimeInterval(-4 * 3600),
                        completed: now.addingTimeInterval(-4 * 3600 + 90),
                        transition: "start"),
                    resources: [
                        resource(id("f", 2), job: 2, type: "docker_container", name: "workspace", transition: "start",
                            agents: [agent(2, resource: id("f", 2), connected: true, lifecycle: "ready")]),
                    ]),
                lastUsed: now.addingTimeInterval(-3600)),
            workspace(3, "docs-preview", docs,
                build: build(3, "docs-preview", docs, status: "starting", transition: "start",
                    job: job(3, "docs-preview", docs, status: "running",
                        created: now.addingTimeInterval(-42),
                        started: now.addingTimeInterval(-40),
                        transition: "start"),
                    resources: [
                        resource(id("f", 3), job: 3, type: "docker_volume", name: "home", transition: "start"),
                        resource(id("f", 4), job: 3, type: "docker_image", name: "docs", transition: "start"),
                        resource(id("f", 5), job: 3, type: "docker_container", name: "workspace", transition: "start"),
                    ]),
                lastUsed: now.addingTimeInterval(-40)),
            workspace(4, "gpu-sandbox", gpu,
                build: build(4, "gpu-sandbox", gpu, status: "stopped", transition: "stop",
                    job: job(4, "gpu-sandbox", gpu, status: "succeeded",
                        created: now.addingTimeInterval(-3 * 86_400 + 2),
                        started: now.addingTimeInterval(-3 * 86_400),
                        completed: now.addingTimeInterval(-3 * 86_400 + 60),
                        transition: "stop"),
                    resources: [
                        resource(id("f", 6), job: 4, type: "docker_container", name: "workspace", transition: "stop",
                            agents: [agent(4, resource: id("f", 6), connected: false, lifecycle: "off")]),
                    ]),
                lastUsed: now.addingTimeInterval(-3 * 86_400), outdated: true),
            workspace(5, "legacy-auth", coderDev,
                build: build(5, "legacy-auth", coderDev, status: "failed", transition: "start",
                    job: job(5, "legacy-auth", coderDev, status: "failed",
                        created: now.addingTimeInterval(-5 * 3600 - 120),
                        started: now.addingTimeInterval(-5 * 3600 - 118),
                        completed: now.addingTimeInterval(-5 * 3600),
                        error: "terraform apply: exit status 1",
                        transition: "start")),
                lastUsed: now.addingTimeInterval(-5 * 3600)),
            workspace(6, "scratch", ubuntu,
                build: build(6, "scratch", ubuntu, status: "stopped", transition: "stop",
                    job: job(6, "scratch", ubuntu, status: "succeeded",
                        created: now.addingTimeInterval(-8 * 86_400 + 2),
                        started: now.addingTimeInterval(-8 * 86_400),
                        completed: now.addingTimeInterval(-8 * 86_400 + 60),
                        transition: "stop"),
                    resources: [
                        resource(id("f", 7), job: 6, type: "docker_container", name: "workspace", transition: "stop",
                            agents: [agent(6, resource: id("f", 7), connected: false, lifecycle: "off")]),
                    ]),
                lastUsed: now.addingTimeInterval(-8 * 86_400), dormant: now.addingTimeInterval(-86_400)),
        ]
    }

    /// `Workspaces-Build.html`: the docs-preview provisioner terminal.
    private static func docsLogLines(now: Date) -> [[String: Any]] {
        let start = Calendar.current.date(bySettingHour: 12, minute: 4, second: 11, of: now) ?? now
        let lines: [(TimeInterval, String, String)] = [
            (0, "Queued", "Terraform 1.9.8"),
            (2, "Plan", "docker_volume.home: Creating..."),
            (3, "Plan", "docker_volume.home: Created"),
            (3, "Plan", "coder_agent.main: Creating..."),
            (4, "Plan", "coder_agent.main: Created"),
            (4, "Plan", "docker_image.docs: Pulling..."),
            (20, "Plan", "docker_image.docs: Created"),
            (21, "Provision resources", "docker_container.workspace: Creating..."),
        ]
        return lines.enumerated().map { index, line in
            log(index + 1, at: start.addingTimeInterval(line.0), line.1, line.2)
        }
    }

    private static func otherLogLines(now: Date) -> [[String: Any]] {
        let start = now.addingTimeInterval(-120)
        let lines: [(TimeInterval, String, String)] = [
            (0, "Queued", "Waiting for a provisioner"),
            (2, "Plan", "Terraform 1.9.8"),
            (58, "Provision resources", "docker_container.workspace: Created"),
        ]
        return lines.enumerated().map { index, line in
            log(index + 1, at: start.addingTimeInterval(line.0), line.1, line.2)
        }
    }

    /// A failed plan whose eighteen lines wrap at large text sizes, so the
    /// log card is taller than its frame before the twenty-line cap.
    static func failedPlanLog(now: Date) -> [ProvisionerJobLog] {
        let start = now.addingTimeInterval(-5 * 3600 - 118)
        let outputs = [
            "module.portabledesktop.data.coder_workspace.me: Reading...",
            "module.portabledesktop.data.coder_workspace_owner.me: Reading...",
            "module.portabledesktop.data.coder_workspace.me: Read complete after 0s [id=6f1c2a0e-0000-4000-8000-000000000005]",
            "module.code-server.coder_script.code_server: Refreshing state... [id=1c4f6b9e-2a3d-4e5f-8a7b-9c0d1e2f3a4b]",
            "module.jetbrains.coder_app.jetbrains[\"IU\"]: Refreshing state... [id=7d8e9f0a-1b2c-3d4e-5f6a-7b8c9d0e1f2a]",
            "docker_volume.home_volume: Refreshing state... [id=coder-legacy-auth-home]",
            "data.coder_parameter.region: Reading...",
            "data.coder_parameter.region: Read complete after 0s [id=us-pittsburgh]",
            "Planning failed. Terraform encountered an error while generating this plan.",
            "Error: Invalid reference",
            "  on main.tf line 214, in resource \"docker_container\" \"workspace\":",
            "  214:   image = docker_image.legacy_auth.image_id",
            "A managed resource \"docker_image\" \"legacy_auth\" has not been declared in the root module.",
            "Error: Unsupported argument",
            "  on modules.tf line 37, in module \"portabledesktop\":",
            "  37:   display_resolution = \"1920x1080\"",
            "An argument named \"display_resolution\" is not expected here.",
            "terraform plan: exit status 1",
        ]
        return logs(outputs.enumerated().map { index, output in
            log(index + 1, at: start.addingTimeInterval(Double(index)), "Plan", output)
        })
    }

    private static func log(_ n: Int, at date: Date, _ stage: String, _ output: String) -> [String: Any] {
        [
            "id": n,
            "created_at": AgentsHarness.stamp(date),
            "log_source": "provisioner",
            "log_level": "info",
            "stage": stage,
            "output": output,
        ]
    }

    private static func metadata(_ display: String, _ key: String, value: String, now: Date) -> [String: Any] {
        [
            "result": [
                "collected_at": AgentsHarness.stamp(now.addingTimeInterval(-9)),
                "age": 9,
                "value": value,
                "error": "",
            ],
            "description": [
                "display_name": display,
                "key": key,
                "script": "",
                "interval": 10,
                "timeout": 5,
            ],
        ]
    }

    // MARK: Startup logs

    static let coderDevAgentID = id("g", 1)
    private static let startupSources: [(id: String, name: String)] = [
        (id("i", 1), "Startup Script"),
        (id("i", 2), "Install dotfiles"),
        (id("i", 3), "code-server"),
    ]

    /// How the harness streams coder-dev-jordan's startup logs.
    enum StartupLogs {
        case full
        /// "Install dotfiles" ends with an error line.
        case failing
        /// The first lines only, as while the scripts still run.
        case partial
        case none
        /// The stream opens and ends, as when watching fails.
        case dropped
    }

    static func agentLogs(now: Date, _ mode: StartupLogs) -> [WorkspaceAgentLog] {
        let script = startupSources[0].id, dotfiles = startupSources[1].id, codeServer = startupSources[2].id
        let esc = "\u{1B}"
        var lines: [(String, String, String)] = [
            (script, "info", "+ set -e"),
            (script, "info", "+ git -C /home/coder/coder pull --ff-only"),
            (dotfiles, "info", "Cloning into '/home/coder/.dotfiles'..."),
            (script, "info", "Already up to date."),
            (codeServer, "info", "Installing code-server 4.96.4"),
            (codeServer, "info", "Downloading  12%\rDownloading  64%\rDownloading 100%"),
            (dotfiles, "info", "\(esc)[32m✔\(esc)[0m Linked .zshrc, .gitconfig and .tmux.conf"),
            (script, "info", "+ make -C /home/coder/coder gen"),
            (script, "debug", "go: downloading github.com/coder/terraform-provider-coder/v2 v2.4.2"),
            (codeServer, "warn", "\(esc)[33mwarn\(esc)[0m  Extension ms-python.python needs a newer VS Code"),
            (codeServer, "info", "HTTP server listening on http://127.0.0.1:13337/"),
            (script, "info", "go run ./scripts/apitypings > site/src/api/typesGenerated.ts"),
            (script, "info", "go run ./scripts/dbgen"),
            (script, "info", "\(esc)[1mGenerated 214 files\(esc)[0m in 41.2s"),
            (script, "info", "+ pnpm --dir site install --frozen-lockfile"),
            (script, "info", "Lockfile is up to date, resolution step is skipped"),
            (script, "info", "Packages: +1342"),
            (script, "info", "Done in 18.6s using pnpm v10.12.4"),
            (script, "info", "Startup script finished"),
        ]
        switch mode {
        case .full: break
        case .failing:
            lines.insert((dotfiles, "error", "error: cannot link .vimrc: /home/coder/.vimrc already exists"), at: 7)
        case .partial: lines = Array(lines.prefix(9))
        case .none, .dropped: lines = []
        }
        let start = now.addingTimeInterval(-180)
        return lines.enumerated().map { index, line in
            AgentsHarness.decode(WorkspaceAgentLog.self, [
                "id": 4001 + index,
                "created_at": AgentsHarness.stamp(start.addingTimeInterval(TimeInterval(index) * 2.137)),
                "output": line.2,
                "level": line.1,
                "source_id": line.0,
            ])
        }
    }

    /// One frame with every line, then the socket stays open.
    static func watchAgentLogs(now: Date, _ mode: StartupLogs) -> @Sendable (String, @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent> {
        let lines = agentLogs(now: now, mode)
        let frame = wire(lines)
        let agentID = coderDevAgentID
        return { id, _ in
            AsyncStream<RealtimeEvent> { continuation in
                continuation.yield(.open)
                if mode == .dropped { continuation.finish() }
                if id == agentID, !lines.isEmpty { continuation.yield(.frame(.text(frame))) }
            }
        }
    }

    private static func logs(_ dicts: [[String: Any]]) -> [ProvisionerJobLog] {
        dicts.map { AgentsHarness.decode(ProvisionerJobLog.self, $0) }
    }

    private static func frames(_ values: [ProvisionerJobLog]) -> [String] {
        values.map { String(decoding: try! WireJSON.encoder.encode($0), as: UTF8.self) }
    }

    private static func wire(_ value: some Encodable) -> String {
        String(decoding: try! WireJSON.encoder.encode(value), as: UTF8.self)
    }

    private static func id(_ group: String, _ n: Int) -> String {
        "6f1c2a0e-0000-4000-8000-0000000001\(group)\(n)"
    }
}
#endif