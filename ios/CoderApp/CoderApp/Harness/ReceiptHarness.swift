#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache

extension ConversationHarness {
    /// Separate blocks within one active turn, including a recovered failure
    /// and a pending check. All timestamps are part timestamps.
    /// `Debug-StepRows`: a finished turn whose open steps mix thoughts,
    /// commands, an edit, a workspace with its link, text and a failure.
    static func stepRows() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(2, "Check the gateway sign-in", status: "waiting", ago: 10, now: now, extra: [:])
        func stamp(_ seconds: Int) -> String { AgentsHarness.stamp(now.addingTimeInterval(Double(seconds - 300))) }
        var history: [[String: Any]] = [[
            "id": 1, "chat_id": chatID, "created_at": stamp(0), "role": "user",
            "content": [["type": "text", "text": "Can the agents sign in to the gateway without raw API keys?"]],
        ]]
        func message(_ role: String, _ parts: [[String: Any]], at time: Int) {
            history.append(["id": history.count + 1, "chat_id": chatID, "created_at": stamp(time), "role": role, "content": parts])
        }
        func thought(_ text: String, _ time: Int, _ seconds: Int) -> [String: Any] {
            ["type": "reasoning", "text": text, "created_at": stamp(time), "completed_at": stamp(time + seconds)]
        }
        func step(_ time: Int, thought first: [String: Any]? = nil, _ calls: [(name: String, args: [String: Any], result: [String: Any])]) {
            var parts = first.map { [$0] } ?? []
            for (index, call) in calls.enumerated() {
                var part: [String: Any] = [
                    "type": "tool-call", "tool_call_id": "row-\(time)-\(index)", "tool_name": call.name, "args": call.args, "created_at": stamp(time),
                ]
                if let command = call.args["command"] as? String {
                    part["parsed_commands"] = command.components(separatedBy: " && ").map { $0.components(separatedBy: " ") }
                }
                parts.append(part)
            }
            message("assistant", parts, at: time)
            for (index, call) in calls.enumerated() {
                message("tool", [["type": "tool-result", "tool_call_id": "row-\(time)-\(index)", "tool_name": call.name, "result": call.result,
                                  "created_at": stamp(time + 2)]], at: time + 2)
            }
        }
        let ok: [String: Any] = ["exit_code": 0, "output": "ok\nHTTP/2 200", "wall_duration_ms": 2_000]
        step(1, thought: thought("The agents should sign in to the gateway with their own tokens, so I will check what it accepts today.", 1, 4), [
            ("execute", ["command": "cd gateway && ls && grep -rn token && head auth.go && curl -I localhost"], ok),
        ])
        step(10, thought: thought("The gateway is up and signs requests in. Next I want to check the token scopes.", 10, 2), [
            ("execute", ["command": "cd gateway && sed -n 1,80p auth.go && grep scope"], ok),
            ("execute", ["command": "grep -rn lifetime && head tokens.go"], ["exit_code": 1, "output": "no match", "wall_duration_ms": 1_000]),
        ])
        message("assistant", [["type": "text", "text": "A short token works. I am adding the scope check now."]], at: 20)
        step(21, thought: thought("A read-only scope is enough here.", 21, 3), [
            ("edit_files", ["files": [["path": "gateway/auth.go", "edits": [["search": "old\n", "replace": "new\nnew\n"]]]]], ["ok": true]),
            ("read_file", ["path": "gateway/auth.go"], ["content": "package gateway"]),
        ])
        step(30, [("create_workspace", ["template": "docker-dev"], ["created": true, "workspace_name": "gateway-check"])])
        message("assistant", [["type": "text", "text": "Yes. The gateway accepts short-lived tokens with a read-only scope."]], at: 40)
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(getChat: { chat }, fetchMessages: { _, _, _ in page }, streamEvents: { _, _ in
            AsyncStream { continuation in continuation.yield(.open) }
        })
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    static func receipts() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(2, "Check the error handling", status: "running", ago: 10, now: now, extra: [:])
        var history: [[String: Any]] = []
        func stamp(_ seconds: Int) -> String { AgentsHarness.stamp(now.addingTimeInterval(Double(seconds - 1500))) }
        func append(_ role: String, _ part: [String: Any], at time: Int) {
            history.append(["id": history.count + 1, "chat_id": chatID, "created_at": stamp(time), "role": role, "content": [part]])
        }
        func tool(_ time: Int, _ name: String, _ args: [String: Any], result: [String: Any]?, seconds: Int = 0) {
            let id = "step-\(time)"
            var call: [String: Any] = ["type": "tool-call", "tool_call_id": id, "tool_name": name, "args": args, "created_at": stamp(time)]
            if let command = args["command"] as? String { call["parsed_commands"] = [command.components(separatedBy: " ")] }
            append("assistant", call, at: time)
            if let result {
                append("tool", ["type": "tool-result", "tool_call_id": id, "tool_name": name, "result": result,
                                "created_at": stamp(time + seconds)], at: time + seconds)
            }
        }
        func run(_ time: Int, _ command: String, _ seconds: Int, exit: Int = 0) {
            tool(time, "execute", ["command": command], result: ["exit_code": exit, "wall_duration_ms": seconds * 1000,
                 "output": exit == 0 ? "ok" : "Check failed"], seconds: seconds)
        }
        func edit(_ time: Int, _ path: String, added: Int, removed: Int) {
            let edit = ["search": String(repeating: "old\n", count: removed), "replace": String(repeating: "new\n", count: added)]
            tool(time, "edit_files", ["files": [["path": path, "edits": [edit]]]], result: ["ok": true])
        }
        let path = "safe_error.go"
        for (time, file) in [path, "safe_error_test.go"].enumerated() {
            tool(time, "read_file", ["path": file], result: ["content": "package errors"])
        }
        edit(5, path, added: 22, removed: 3)
        run(10, "go build ./...", 4)
        edit(15, "safe_error_test.go", added: 14, removed: 1)
        run(16, "go test ./...", 18, exit: 1)
        edit(36, path, added: 6, removed: 1)
        run(38, "go test ./...", 17, exit: 1)
        edit(56, "safe_error_test.go", added: 6, removed: 1)
        run(57, "gofmt -w .", 1)
        run(59, "go vet ./...", 6)
        run(66, "go test ./...", 39)
        run(106, "git status", 1)
        run(108, "git diff", 1)
        append("assistant", ["type": "text", "text": "Tests pass. Now a mutation check: return the raw error from `safeError`."], at: 110)
        run(111, "go test ./...", 3, exit: 1)
        append("assistant", ["type": "text", "text": "The mutation failed all 17 cases. The file is restored. Committing now."], at: 116)
        run(117, "git commit", 4)
        append("assistant", ["type": "text", "text": "Zero behind `origin/main`. Pushing."], at: 122)
        run(123, "git push", 4)
        run(141, "gh pr checks --watch", 811, exit: 1)
        append("assistant", ["type": "text", "text": "The first commit had the same gofumpt issue. Applying gofumpt, then the gci check."], at: 960)
        run(993, "gofumpt -w .", 1)
        tool(1009, "execute", ["command": "gh pr checks --watch"], result: nil)
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(getChat: { chat }, fetchMessages: { _, _, _ in page }, streamEvents: { _, _ in
            AsyncStream { continuation in continuation.yield(.open) }
        })
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}
#endif
