#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Running tool cards for the label shimmer (#B50): eight at once, the same
/// eight finished (the idle baseline), one that finishes after 4 s, and a
/// turn that is still thinking.
@MainActor
enum ToolShimmerHarness {
    enum Variant { case many, finished, finishing, thinking }

    private static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 14)

    static func model(_ variant: Variant) -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(14, "Fix the provisioner timeout", status: "running", ago: 5, now: now, extra: [:])
        var history: [[String: Any]] = [message(1, "user", now, [["type": "text", "text": "Build it and run the timeout test."]])]
        // One assistant message with parallel calls: a call is running
        // only while no later message follows it.
        var calls: [[String: Any]] = []
        var results: [[String: Any]] = []
        func pair(_ callID: String, _ name: String, _ args: [String: Any], parsed: [[String]]? = nil, result: [String: Any]) {
            var call: [String: Any] = ["type": "tool-call", "tool_call_id": callID, "tool_name": name, "args": args]
            if let parsed { call["parsed_commands"] = parsed }
            calls.append(call)
            results.append(["type": "tool-result", "tool_call_id": callID, "tool_name": name, "result": result])
        }
        let ok: [String: Any] = ["output": "ok", "exit_code": 0, "wall_duration_ms": 2400]
        var finishFrame: String?
        var statusFrame: String?
        switch variant {
        case .thinking:
            // A running status with no output yet shows the thinking row.
            let events: [[String: Any]] = [["type": "status", "chat_id": chatID, "status": ["status": "running"]]]
            statusFrame = String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        case .finishing:
            pair("finishing", "execute", ["command": "go test ./provisionerd -run Timeout"], parsed: [
                ["go", "test", "./provisionerd", "-run", "Timeout"],
            ], result: ok)
            let result = message(3, "tool", now, results)
            let events: [[String: Any]] = [["type": "message", "chat_id": chatID, "message": result]]
            finishFrame = String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        case .many, .finished:
            pair("test", "execute", ["command": "go test ./provisionerd/... -count=200 -run Timeout"], parsed: [
                ["go", "test", "./provisionerd/...", "-count=200", "-run", "Timeout"],
            ], result: ok)
            pair("build", "execute", ["command": "make build"], parsed: [["make", "build"]], result: ok)
            pair("lint", "execute", ["command": "golangci-lint run ./..."], parsed: [["golangci-lint", "run", "./..."]], result: ok)
            pair("read", "read_file", ["path": "provisionerd/runner/runner.go"], result: ["content": "package runner\n"])
            pair("write", "write_file", ["path": "provisionerd/runner/timeout.go", "content": "package runner\n"], result: ["ok": true])
            pair("output", "process_output", ["process_id": "8c1f2a90-5d1e"],
                 result: ["output": "listening on :3000", "command": "bun run dev --port 3000", "exit_code": 0])
            pair("acp", "acp_interrupt_agent", ["harness_id": "claude-code"],
                 result: ["harness_id": "claude-code", "harness_display_name": "Claude Code"])
            pair("edit", "edit_files", ["files": [[
                "path": "provisionerd/runner/runner.go",
                "edits": [["search": "func (r *Runner) heartbeat() {}", "replace": "func (r *Runner) heartbeat() { r.clock.Tick() }"]],
            ]]], result: ["ok": true])
        }
        if !calls.isEmpty { history.append(message(2, "assistant", now, calls)) }
        if variant == .finished { history.append(message(3, "tool", now, results)) }
        let all = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ]).messages
        let frame = finishFrame
        let status = statusFrame
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in ChatMessagesResponse(messages: all, queuedMessages: [], hasMore: false) },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    if let status { continuation.yield(.frame(.text(status))) }
                    guard let frame else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(4))
                        continuation.yield(.frame(.text(frame)))
                    }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func message(_ id: Int64, _ role: String, _ now: Date, _ content: [[String: Any]]) -> [String: Any] {
        ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
    }
}
#endif
