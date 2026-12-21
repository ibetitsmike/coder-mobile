#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache

/// Workspace tool cards with canned build logs: a finished create, a failed
/// start whose log overflowed, and a running start whose log streams a line
/// every 700 ms and never ends.
@MainActor
enum BuildLogHarness {
    private static let n = 16

    static func model() -> ConversationModel {
        let now = Date()
        var workspaceObject = WorkspacesHarness.sampleWorkspaces(now: now)[0]
        var latest = workspaceObject["latest_build"] as? [String: Any] ?? [:]
        latest["id"] = "b-run"
        latest["status"] = "starting"
        workspaceObject["latest_build"] = latest
        let workspace = AgentsHarness.decode(Workspace.self, workspaceObject)
        func build(_ id: String, overflowed: Bool) -> WorkspaceBuild {
            var object = latest
            object["id"] = id
            object["status"] = "running"
            var job = object["job"] as? [String: Any] ?? [:]
            job["logs_overflowed"] = overflowed
            object["job"] = job
            return AgentsHarness.decode(WorkspaceBuild.self, object)
        }
        let chat = AgentsHarness.chat(n, "Bring up the docs preview", status: "running", ago: 10, now: now, extra: [
            "workspace_id": workspace.id, "build_id": "b-run",
        ])
        let history: [[String: Any]] = [
            message(1, "user", now, -600, [["type": "text", "text": "Create docs-site, then start the preview and my dev workspace."]]),
            message(2, "assistant", now, -590, [call("create1", "create_workspace", ["template": "docker-dev", "name": "docs-site"])]),
            message(3, "tool", now, -500, [result("create1", "create_workspace", [
                "created": true, "owner_name": "jordan", "workspace_name": "docs-site", "build_id": "b-done",
            ])]),
            message(4, "assistant", now, -490, [call("start1", "start_workspace", ["workspace": "preview"])]),
            message(5, "tool", now, -420, [result("start1", "start_workspace", [
                "workspace_name": "preview", "build_id": "b-fail",
                "error": "terraform apply failed: docker image docs-preview:latest not found",
            ])]),
            message(6, "assistant", now, -60, [call("start2", "start_workspace", ["workspace": "coder-dev-jordan"])]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let doneBuild = build("b-done", overflowed: false)
        let failedBuild = build("b-fail", overflowed: true)
        let finished = logs(finishedLines(now.addingTimeInterval(-590)))
        let failed = logs(failedLines(now.addingTimeInterval(-490)))
        let running = logs(runningLines(now.addingTimeInterval(-60)))
        let buildLogs = WorkspaceBuildLogService(
            workspace: { _ in workspace },
            build: { id in id == "b-fail" ? failedBuild : doneBuild },
            logs: { id in
                try await Task.sleep(for: .milliseconds(600))
                return id == "b-done" ? finished : id == "b-fail" ? failed : []
            },
            watchLogs: { _, after in
                AsyncStream { continuation in
                    let task = Task {
                        let start = await after() ?? -1
                        // `-CoderBuildLogBurst <n>`: the reconnect replays n earlier
                        // lines at once, as the server does for `after=-1`.
                        let burst = UserDefaults.standard.integer(forKey: "CoderBuildLogBurst")
                        if burst > 0, start < 0 {
                            await ListPerfProbe.measureBurst(lines: burst, template: running[0]) {
                                continuation.yield(.frame(.text(String(decoding: try! WireJSON.encoder.encode($0), as: UTF8.self))))
                            }
                        }
                        for line in running where line.id > start {
                            try? await Task.sleep(for: .milliseconds(700))
                            guard !Task.isCancelled else { return }
                            continuation.yield(.frame(.text(String(decoding: try! WireJSON.encoder.encode(line), as: UTF8.self))))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            buildLogs: buildLogs
        )
        return ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func call(_ id: String, _ name: String, _ args: [String: Any]) -> [String: Any] {
        ["type": "tool-call", "tool_call_id": id, "tool_name": name, "args": args]
    }

    private static func result(_ id: String, _ name: String, _ result: [String: Any]) -> [String: Any] {
        ["type": "tool-result", "tool_call_id": id, "tool_name": name, "result": result]
    }

    private static func message(
        _ id: Int64, _ role: String, _ now: Date, _ offset: TimeInterval, _ content: [[String: Any]]
    ) -> [String: Any] {
        [
            "id": id, "chat_id": String(format: "6f1c2a0e-0000-4000-8000-%012d", n),
            "created_at": AgentsHarness.stamp(now.addingTimeInterval(offset)), "role": role, "content": content,
        ]
    }

    private typealias Line = (seconds: Double, stage: String, level: String, output: String)

    private static func finishedLines(_ start: Date) -> [[String: Any]] {
        lines(start, [
            (0, "Setting up", "info", ""),
            (1, "Parsing template parameters", "info", ""),
            (2, "Planning infrastructure", "info", "Initializing the backend..."),
            (4, "Planning infrastructure", "info", "Initializing provider plugins..."),
            (9, "Planning infrastructure", "info", "Terraform has been successfully initialized!"),
            (12, "Planning infrastructure", "info", "Plan: 4 to add, 0 to change, 0 to destroy."),
            (13, "Starting workspace", "info", "docker_volume.home: Creating..."),
            (15, "Starting workspace", "info", "docker_volume.home: Creation complete after 1s [id=coder-docs-site-home]"),
            (16, "Starting workspace", "info", "coder_agent.main: Creating..."),
            (18, "Starting workspace", "warn", "Warning: Argument is deprecated (startup_script_behavior)"),
            (31, "Starting workspace", "info", "docker_container.workspace[0]: Creation complete after 13s"),
            (32, "Starting workspace", "info", "Apply complete! Resources: 4 added, 0 changed, 0 destroyed."),
            (33, "Cleaning Up", "info", ""),
        ])
    }

    private static func failedLines(_ start: Date) -> [[String: Any]] {
        lines(start, [
            (0, "Setting up", "info", ""),
            (2, "Planning infrastructure", "info", "Initializing the backend..."),
            (6, "Planning infrastructure", "info", "Plan: 2 to add, 0 to change, 0 to destroy."),
            (7, "Starting workspace", "info", "docker_container.workspace[0]: Creating..."),
            (9, "Starting workspace", "error", "Error: Unable to find image 'docs-preview:latest' locally"),
            (9, "Starting workspace", "error", "Error: terraform apply failed: docker image docs-preview:latest not found"),
        ])
    }

    private static func runningLines(_ start: Date) -> [[String: Any]] {
        var steps: [Line] = [
            (0, "Setting up", "info", ""),
            (1, "Planning infrastructure", "info", "Initializing the backend..."),
            (3, "Planning infrastructure", "info", "Initializing provider plugins..."),
            (6, "Planning infrastructure", "info", "Plan: 0 to add, 1 to change, 0 to destroy."),
        ]
        for second in 0..<16 {
            steps.append((Double(7 + second * 3), "Starting workspace", "info",
                          "docker_container.workspace[0]: Still modifying... [\(second * 10 + 10)s elapsed]"))
        }
        return lines(start, steps)
    }

    private static func lines(_ start: Date, _ steps: [Line]) -> [[String: Any]] {
        steps.enumerated().map { index, step in
            [
                "id": index + 1, "created_at": AgentsHarness.stamp(start.addingTimeInterval(step.seconds)),
                "log_source": "provisioner", "log_level": step.level, "stage": step.stage, "output": step.output,
            ]
        }
    }

    private static func logs(_ objects: [[String: Any]]) -> [ProvisionerJobLog] {
        objects.map { AgentsHarness.decode(ProvisionerJobLog.self, $0) }
    }
}
#endif
