#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import Observation
import QueryCache

/// Create and start cards with canned agent startup logs.
/// `Debug-WorkspaceAgentLogs`: finished calls; the start call's build is the
/// running latest build, so its card shows the agent log with the overflow
/// alert, while the create card's older build shows none and the stop card
/// never has one. `Debug-WorkspaceAgentLogsRunning`: a running start call
/// whose build finishes after 4 s; the agent then waits 2 s before its log
/// streams a line every 600 ms.
@MainActor
enum AgentLogHarness {
    private static let n = 17

    @MainActor
    @Observable
    final class WatchedWorkspace {
        var workspace: Workspace
        init(_ workspace: Workspace) { self.workspace = workspace }
    }

    static func model(running: Bool) -> ConversationModel {
        let now = Date()
        var workspaceObject = WorkspacesHarness.sampleWorkspaces(now: now)[0]
        var latest = workspaceObject["latest_build"] as? [String: Any] ?? [:]
        latest["id"] = "b-start"
        latest["status"] = running ? "starting" : "running"
        workspaceObject["latest_build"] = latest
        var workspace = AgentsHarness.decode(Workspace.self, workspaceObject)
        let agentIndex = workspace.latestBuild.resources.firstIndex { !($0.agents ?? []).isEmpty } ?? 0
        let agentID = workspace.latestBuild.resources[agentIndex].agents?.first?.id ?? ""
        if !running { workspace.latestBuild.resources[agentIndex].agents?[0].logsOverflowed = true }
        let watched = WatchedWorkspace(workspace)
        let fetched = workspace

        let chat = AgentsHarness.chat(n, "Start my dev workspace", status: running ? "running" : "waiting", ago: 10, now: now, extra: [
            "workspace_id": workspace.id, "build_id": "b-start", "agent_id": agentID,
        ])
        var history: [[String: Any]] = [
            message(1, "user", now, -900, [["type": "text", "text": "Create docs-site, stop it, then start my dev workspace."]]),
            message(2, "assistant", now, -890, [call("create1", "create_workspace", ["template": "docker-dev", "name": "docs-site"])]),
            message(3, "tool", now, -800, [result("create1", "create_workspace", [
                "created": true, "owner_name": "jordan", "workspace_name": "docs-site", "build_id": "b-create",
            ])]),
            message(4, "assistant", now, -790, [call("stop1", "stop_workspace", ["workspace": "docs-site"])]),
            message(5, "tool", now, -760, [result("stop1", "stop_workspace", ["workspace_name": "docs-site", "build_id": "b-stop"])]),
            message(6, "assistant", now, -120, [call("start1", "start_workspace", ["workspace": "coder-dev-jordan"])]),
        ]
        if !running {
            history.append(message(7, "tool", now, -60, [result("start1", "start_workspace", [
                "workspace_name": "coder-dev-jordan", "build_id": "b-start",
            ])]))
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let buildLines = buildLogs(now.addingTimeInterval(-120))
        let agentLines = agentLogs(now.addingTimeInterval(-60))
        let build = AgentsHarness.decode(WorkspaceBuild.self, latest)
        let service = WorkspaceBuildLogService(
            workspace: { _ in fetched },
            build: { _ in build },
            logs: { _ in buildLines },
            watchLogs: { _, after in
                AsyncStream { continuation in
                    let task = Task {
                        let start = await after() ?? -1
                        for line in buildLines where line.id > start {
                            try? await Task.sleep(for: .milliseconds(500))
                            guard !Task.isCancelled else { return }
                            continuation.yield(.frame(.text(String(decoding: try! WireJSON.encoder.encode(line), as: UTF8.self))))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            watchAgentLogs: { _, after in
                AsyncStream { continuation in
                    let task = Task {
                        let start = await after()
                        let pending = agentLines.filter { $0.id > start }
                        guard running else {
                            continuation.yield(.frame(.text(String(decoding: try! WireJSON.encoder.encode(pending), as: UTF8.self))))
                            return
                        }
                        try? await Task.sleep(for: .seconds(2))
                        for line in pending {
                            try? await Task.sleep(for: .milliseconds(600))
                            guard !Task.isCancelled else { return }
                            continuation.yield(.frame(.text(String(decoding: try! WireJSON.encoder.encode([line]), as: UTF8.self))))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        let conversation = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            buildLogs: service
        )
        let model = ConversationModel(chatID: chat.id, service: conversation, cache: QueryCache(), registry: ChatStoreRegistry())
        model.buildLogs.watchedWorkspace = { watched.workspace }
        if running {
            Task {
                try? await Task.sleep(for: .seconds(4))
                watched.workspace.latestBuild.status = .running
            }
        }
        return model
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

    private static func buildLogs(_ start: Date) -> [ProvisionerJobLog] {
        let steps: [(Double, String, String)] = [
            (0, "Setting up", ""),
            (1, "Planning infrastructure", "Initializing the backend..."),
            (3, "Planning infrastructure", "Plan: 0 to add, 1 to change, 0 to destroy."),
            (4, "Starting workspace", "docker_container.workspace[0]: Modifying..."),
            (16, "Starting workspace", "docker_container.workspace[0]: Modifications complete after 12s"),
            (17, "Cleaning Up", ""),
        ]
        return steps.enumerated().map { index, step in
            AgentsHarness.decode(ProvisionerJobLog.self, [
                "id": index + 1, "created_at": AgentsHarness.stamp(start.addingTimeInterval(step.0)),
                "log_source": "provisioner", "log_level": "info", "stage": step.1, "output": step.2,
            ])
        }
    }

    private static func agentLogs(_ start: Date) -> [WorkspaceAgentLog] {
        let esc = "\u{1B}"
        let steps: [(Double, String, String)] = [
            (0, "info", "\(esc)[1mcoder-dev\(esc)[0m: running startup script"),
            (1, "info", "+ sudo apt-get update -qq"),
            (4, "info", "\(esc)[33mW: Some index files failed to download. They have been ignored.\(esc)[0m"),
            (5, "info", "Downloading code-server... 10%\rDownloading code-server... 55%\rDownloading code-server... 100%"),
            (9, "info", "\(esc)[32m✔\(esc)[0m code-server 4.96.4 installed"),
            (10, "info", "\(esc)[2K\(esc)[36minfo\(esc)[39m  Starting code-server on http://localhost:13337"),
            (14, "error", "curl: (7) Failed to connect to registry.npmjs.org port 443"),
            (19, "info", "\(esc)[38;5;208mpnpm\(esc)[0m install: 1,284 packages in 14.2s"),
            (20, "warn", "startup script exceeded 15s"),
            (21, "info", "Startup script completed in 21s"),
        ]
        return steps.enumerated().map { index, step in
            AgentsHarness.decode(WorkspaceAgentLog.self, [
                "id": index + 1, "created_at": AgentsHarness.stamp(start.addingTimeInterval(step.0)),
                "output": step.2, "level": step.1, "source_id": "c3a6e5a4-0000-4000-8000-000000000001",
            ])
        }
    }
}
#endif
