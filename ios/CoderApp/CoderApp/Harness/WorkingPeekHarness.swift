#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache

/// `Debug-WorkingPeek`: a running turn whose steps stream in every second or
/// two with collapsed steps on, so the block's newest steps slide. It ends
/// with a streamed reply, which hides them.
extension ConversationHarness {
    static func workingPeek() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(2, "Fix the flaky cart total test", status: "running", ago: 2, now: now, extra: [:])
        func message(_ id: Int, _ role: String, _ content: [[String: Any]]) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": [message(1, "user", [["type": "text", "text": "The cart total test fails about one run in ten. Find out why and fix it."]])],
            "queued_messages": [], "has_more": false,
        ])
        func frame(_ events: [[String: Any]]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        }
        func part(_ role: String, _ part: [String: Any]) -> [String: Any] {
            ["type": "message_part", "chat_id": chatID, "message_part": ["role": role, "part": part]]
        }
        var frames: [(text: String, pause: Int)] = [(frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]]), 900)]
        var nextID = 2
        var pending: [[String: Any]] = []
        func thought(_ text: String) {
            let content: [String: Any] = ["type": "reasoning", "text": text]
            frames.append((frame([part("assistant", content)]), 1_800))
            pending.append(content)
        }
        func step(_ name: String, _ args: [String: Any], _ result: [String: Any], runs: Int = 1_400) {
            let id = "peek-\(nextID)"
            var call: [String: Any] = ["type": "tool-call", "tool_call_id": id, "tool_name": name, "args": args,
                                       "created_at": AgentsHarness.stamp(now)]
            if let command = args["command"] as? String { call["parsed_commands"] = [command.components(separatedBy: " ")] }
            let output: [String: Any] = ["type": "tool-result", "tool_call_id": id, "tool_name": name, "result": result,
                                         "created_at": AgentsHarness.stamp(now.addingTimeInterval(Double(runs) / 1000))]
            frames.append((frame([part("assistant", call)]), runs))
            frames.append((frame([
                ["type": "message", "chat_id": chatID, "message": message(nextID, "assistant", pending + [call])],
                ["type": "message", "chat_id": chatID, "message": message(nextID + 1, "tool", [output])],
            ]), 900))
            pending = []
            nextID += 2
        }
        step("read_file", ["path": "cart/total_test.go"], ["content": "package cart"])
        step("read_file", ["path": "cart/total.go"], ["content": "package cart"])
        thought("**The rounding order**\n\nEach line rounds before the sum.")
        step("execute", ["command": "go test ./cart -count=20"], ["exit_code": 1, "output": "FAIL"], runs: 2_600)
        step("edit_files", ["files": [["path": "cart/total.go", "edits": [["search": "old\n", "replace": "new\nnew\n"]]]]], ["ok": true])
        step("execute", ["command": "gofmt -l ."], ["exit_code": 0, "output": ""])
        step("execute", ["command": "go test ./cart -count=200"], ["exit_code": 0, "output": "ok"], runs: 6_000)
        for text in ["The test compared floats. ", "Totals now add up in integer cents, ", "and 200 runs pass."] {
            frames.append((frame([part("assistant", ["type": "text", "text": text])]), 700))
        }
        let script = frames
        let service = ConversationService(getChat: { chat }, fetchMessages: { _, _, _ in page }, streamEvents: { _, _ in
            AsyncStream { continuation in
                continuation.yield(.open)
                let task = Task {
                    for frame in script {
                        continuation.yield(.frame(.text(frame.text)))
                        try? await Task.sleep(for: .milliseconds(frame.pause))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        })
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}
#endif
