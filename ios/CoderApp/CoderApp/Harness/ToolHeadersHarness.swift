#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// One of each card whose header the web labels from its input (#B48): a
/// long chained command with its parsed summary and a duration, the same
/// without a summary, a killed, a failed and a running command, process
/// output, a read, a write, a one-file edit and a plan.
@MainActor
enum ToolHeadersHarness {
    private static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 13)

    static func model() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(13, "Fix the provisioner timeout", status: "running", ago: 5, now: now, extra: [:])
        var history: [[String: Any]] = [message(1, "user", now, [["type": "text", "text": "Build it and run the timeout test."]])]
        var id: Int64 = 1
        func pair(_ callID: String, _ name: String, _ args: [String: Any], parsed: [[String]]? = nil, result: [String: Any]?) {
            id += 1
            var call: [String: Any] = ["type": "tool-call", "tool_call_id": callID, "tool_name": name, "args": args]
            if let parsed { call["parsed_commands"] = parsed }
            history.append(message(id, "assistant", now, [call]))
            guard let result else { return }
            id += 1
            history.append(message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": callID, "tool_name": name, "result": result,
            ]]))
        }
        let chained = "cd services/provisioner && make build && go vet ./... && go test ./... -run Foo && golangci-lint run"
        pair("chained", "execute", ["command": chained], parsed: [
            ["cd", "services/provisioner"], ["make", "build"], ["go", "vet", "./..."], ["go", "test", "./...", "-run", "Foo"],
            ["golangci-lint", "run"],
        ], result: ["output": "ok  \tgithub.com/coder/coder/v2/provisionerd\t2.4s", "exit_code": 0, "wall_duration_ms": 2400])
        pair("raw", "execute", ["command": "cd x && make build && go test ./... -run Foo"],
             result: ["output": "ok", "exit_code": 0, "wall_duration_ms": 61_000])
        pair("killed", "execute", ["command": "npm run dev -- --port 3000"], parsed: [["npm", "run", "dev", "--", "--port", "3000"]],
             result: ["output": "ready on :3000", "canceled": true, "wall_duration_ms": 95_000])
        pair("failed", "execute", ["command": "go test ./provisionerd -run TestRunnerTimeout"], parsed: [
            ["go", "test", "./provisionerd", "-run", "TestRunnerTimeout"],
        ], result: ["output": "--- FAIL: TestRunnerTimeout (2.01s)\nFAIL", "exit_code": 1, "wall_duration_ms": 2010])
        pair("bash", "bash", ["command": "set -e\ncd site\npnpm test", "description": "Run the site tests"],
             result: ["output": "Tests  128 passed", "exit_code": 0, "wall_duration_ms": 8100, "note": "This workspace agent is older than this server."])
        pair("bash-failed", "bash", ["command": "make lint", "description": "Lint the server"],
             result: ["output": "2 issues", "exit_code": 2, "wall_duration_ms": 900])
        pair("bash-background", "bash", ["command": "pnpm dev", "description": "Start the dev server", "async_after_ms": 0],
             result: ["success": true, "exit_code": 0, "backgrounded": true, "background_process_id": "p1"])
        pair("bash-tool", "bash", ["command": "coder tool list_agents", "description": "List the agents"], result: ["agents": [["name": "review"]]])
        pair("output", "process_output", ["process_id": "8c1f2a90-5d1e"],
             result: ["output": "listening on :3000", "command": "bun run dev --port 3000", "exit_code": 0])
        pair("read", "read_file", ["path": "provisionerd/runner/runner.go"], result: ["content": "package runner\n\nfunc (r *Runner) heartbeat() {}\n"])
        pair("write", "write_file", ["path": "provisionerd/runner/timeout.go", "content": "package runner\n\nconst timeout = 30\n"],
             result: ["ok": true])
        pair("edit", "edit_files", ["files": [[
            "path": "provisionerd/runner/runner.go",
            "edits": [["search": "func (r *Runner) heartbeat() {}", "replace": "func (r *Runner) heartbeat() { r.clock.Tick() }"]],
        ]]], result: ["ok": true])
        pair("plan", "propose_plan", ["path": "docs/PLAN.md"], result: ["content": "# Plan\n\n1. Fix the heartbeat.\n"])
        pair("running", "execute", ["command": "go test ./provisionerd/... -count=200 -run Timeout"], parsed: [
            ["go", "test", "./provisionerd/...", "-count=200", "-run", "Timeout"],
        ], result: nil)
        let all = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ]).messages
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in ChatMessagesResponse(messages: all, queuedMessages: [], hasMore: false) },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func message(_ id: Int64, _ role: String, _ now: Date, _ content: [[String: Any]]) -> [String: Any] {
        ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
    }
}
#endif
