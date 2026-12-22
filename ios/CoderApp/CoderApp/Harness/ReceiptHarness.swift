#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache

extension ConversationHarness {
    /// Separate blocks within one active turn, including a recovered failure
    /// and a pending check. All timestamps are part timestamps.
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
