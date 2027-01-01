#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// The opened card of a `bash` call with the tools that its command ran.
/// Cards has a card of each kind, Many has 60 calls of which 22 failed, and
/// Failed cannot load them until the second try. In Client the command still
/// runs and the chat waits for a client. In Live it runs too, and its calls come and end one after the other.
@MainActor
enum InnerToolsHarness {
    nonisolated static let screenIDs = ["Debug-Inner-Cards", "Debug-Inner-Many", "Debug-Inner-Failed", "Debug-Inner-Client", "Debug-Inner-Live"]

    private actor Attempts {
        var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        let n = 57
        let chat = AgentsHarness.chat(n, "Raise the retry limit", status: id == "Debug-Inner-Client" ? "requires_action" : id == "Debug-Inner-Live" ? "running" : "waiting", ago: 60, now: now, extra: [:])
        var history: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Raise the retry limit to five."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "tool-call", "tool_call_id": "call-bash", "tool_name": "bash",
                 "args": ["command": "node scripts/retries.js --limit 5", "description": "Change the limit in every client"]],
                ["type": "text", "text": "The limit is five in every client."],
            ]),
            ToolMediaHarness.message(n, 3, "tool", now, -90, [[
                "type": "tool-result", "tool_call_id": "call-bash", "tool_name": "bash",
                "result": ["output": "3 files changed", "exit_code": 0],
            ]]),
        ]
        func bashCall(_ command: String, _ description: String) -> [String: Any] {
            ["type": "tool-call", "tool_call_id": "call-bash", "tool_name": "bash", "args": ["command": command, "description": description]]
        }
        if id == "Debug-Inner-Client" {
            history = [history[0], ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                bashCall("coder tool open_page --url http://localhost:3000", "Look at the page in the browser"),
            ])]
        }
        let edit: [String: Any] = ["files": [["path": "src/http/client.ts", "edits": [["search": "retries = 3", "replace": "retries = 5"]]]]]
        let diff = "--- a/src/http/client.ts\n+++ b/src/http/client.ts\n@@ -12,3 +12,3 @@\n export const timeout = 30;\n-export const retries = 3;\n+export const retries = 5;\n export const backoff = 2;\n"
        func completed(_ value: Any) -> [String: Any] { ["status": "completed", "content": [["type": "json", "json": value]]] }
        func stopped(_ status: String, _ message: String) -> [String: Any] {
            ["status": status, "error": ["code": status, "message": message]]
        }
        var calls: [[String: Any]] = []
        func add(_ tool: String, _ input: Any?, _ result: [String: Any], state: String = "completed", extra: [String: Any] = [:]) {
            let number = calls.count + 1
            var call: [String: Any] = [
                "key": [
                    "organization_id": AgentsHarness.organizationID, "chat_id": chat.id, "assistant_message_id": 2,
                    "provider_call_id": "call-bash", "request_id": String(format: "00000000-0000-4000-8000-%012d", number),
                ],
                "tool_id": tool, "state": state, "seq": 2, "result": result,
                "created_at": AgentsHarness.stamp(now.addingTimeInterval(-99 + Double(number) / 100)),
            ]
            call["input"] = input
            calls.append(call.merging(extra) { $1 })
        }
        if id == "Debug-Inner-Many" {
            for index in 0..<60 {
                let path = ["path": "src/clients/client\(index).ts"]
                if index < 22 {
                    add("builtin:read_file", path, stopped("failed", "file not found"), state: "failed")
                } else {
                    add("builtin:read_file", path, completed(["content": "export const retries = 3;"]))
                }
            }
        } else {
            add("builtin:read_file", ["path": "src/http/client.ts"], completed(["content": "export const retries = 3;"]))
            add("builtin:read_file", ["path": "src/git/client.ts"], completed(["content": "export const retries = 3;"]))
            add("builtin:edit_files", edit, completed(["files": [["path": "src/http/client.ts", "diff": diff]]]))
            add("builtin:edit_files", edit, completed(["files": []]), extra: ["rewritten_by": "guard"])
            add("builtin:write_file", ["path": "src/secrets.ts", "content": "x"], stopped("denied", "the path is protected"), state: "denied")
            add("mcp:gone/list_issues", ["query": "retries"], completed(["issues": []]))
            add("builtin:edit_files", nil, ["status": "completed"])
        }
        let isLive = id == "Debug-Inner-Live"
        if isLive {
            // Long enough that the card can scroll away.
            let request = (1...60).map { "Client \($0) gets five retries." }.joined(separator: "\n\n")
            history = [
                ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Raise the retry limit."]]),
                ToolMediaHarness.message(n, 2, "assistant", now, -100, [["type": "text", "text": request], bashCall("node scripts/retries.js --limit 5", "Change the limit in every client")]),
            ]
        }
        let events = (isLive ? calls : []).flatMap { call in
            [call.filter { $0.key != "result" }.merging(["state": "started", "seq": 1]) { $1 }, call]
        }.enumerated().map { index, call in
            String(decoding: try! JSONSerialization.data(withJSONObject: ["cursor": index + 1, "call": call]), as: UTF8.self)
        }
        let snapshot = AgentsHarness.decode(ChatNestedCallSnapshot.self, ["calls": calls])
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let attempts = Attempts()
        let failsFirst = id == "Debug-Inner-Failed"
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            fetchNestedCalls: { _ in
                if failsFirst {
                    try await Task.sleep(for: .seconds(6))
                    if await attempts.next() == 1 { throw URLError(.networkConnectionLost) }
                }
                return isLive ? .init(calls: [], cursor: 0) : snapshot
            },
            watchNestedCalls: { _ in
                NSLog("inner watch opens")
                return AsyncStream { continuation in
                    let sends = Task {
                        continuation.yield(.open)
                        for (index, event) in events.enumerated() {
                            try await Task.sleep(for: .seconds(index.isMultiple(of: 2) ? 2 : 1))
                            continuation.yield(.frame(.text(event)))
                        }
                    }
                    continuation.onTermination = { _ in
                        sends.cancel()
                        NSLog("inner watch closes")
                    }
                }
            }
        )
        let model = ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
        return AnyView(HarnessConversation(
            model: model,
            composer: { ConversationHarness.composer(for: $0, chat: chat) },
            workspaceName: "service"
        ))
    }
}
#endif
