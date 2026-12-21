#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// A forty-row thread in two pages whose stream adds ten command cards in quick
/// succession, then a new prompt, for checking follow-bottom and the jump
/// button.
@MainActor
enum LongConversationHarness {
    private static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 9)

    static func model() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(9, "Stabilize the provisioner suite", status: "running", ago: 30, now: now, extra: [:])
        var history: [[String: Any]] = []
        var id: Int64 = 0
        for turn in 1...10 {
            id += 1
            history.append(message(id, "user", now, [["type": "text", "text": "Turn \(turn): run the provisioner suite again."]]))
            id += 1
            history.append(message(id, "assistant", now, [
                ["type": "text", "text": "Running the suite for turn \(turn)."],
                ["type": "tool-call", "tool_call_id": "call-\(turn)", "tool_name": "execute", "args": ["command": "go test ./provisionerd -count=\(turn * 10)"]],
            ]))
            id += 1
            history.append(message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": "call-\(turn)", "tool_name": "execute",
                "result": ["output": (1...6).map { "ok  \tprovisionerd/case\($0)\t0.\($0)1s" }.joined(separator: "\n"), "exit_code": 0],
            ]]))
            id += 1
            history.append(message(id, "assistant", now, [["type": "text", "text": "Turn \(turn) passed. Every case finished under a second."]]))
        }
        // Two pages, so scrolling to the top also loads older messages.
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history[20...].reversed()), "queued_messages": [], "has_more": true,
        ])
        let older = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history[..<20].reversed()), "queued_messages": [], "has_more": false,
        ])
        let burst = burstFrames(startID: id + 1, now: now)
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in
                guard beforeID != nil else { return page }
                try? await Task.sleep(for: .milliseconds(500))
                return older
            },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    let task = Task {
                        try? await Task.sleep(for: .seconds(4))
                        for (delay, frame) in burst {
                            try? await Task.sleep(for: .milliseconds(delay))
                            continuation.yield(.frame(.text(frame)))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    /// Forty turns whose rows range from one line to several screens, in one
    /// page and with no stream, for checking that a slow drag up through rows
    /// that were never laid out moves the content exactly with the finger.
    static func variedModel() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(10, "Audit the provisioner timeouts", status: "waiting", ago: 30, now: now, extra: [:])
        let sentence = "The provisioner waits for the heartbeat before it marks the job, so the timeout only fires when the agent stops reporting."
        var history: [[String: Any]] = []
        var id: Int64 = 0
        for turn in 1...40 {
            id += 1
            let prompt = Array(repeating: "Turn \(turn): check the timeout path again.", count: turn % 4 + 1).joined(separator: " ")
            history.append(message(id, "user", now, [["type": "text", "text": prompt]]))
            id += 1
            let paragraphs = (0...(turn % 5)).map { _ in Array(repeating: sentence, count: turn % 3 + 1).joined(separator: " ") }
            let code = (1...(turn % 7 * 3 + 1)).map { "    step\($0) := runner.Next(ctx) // turn \(turn)" }.joined(separator: "\n")
            history.append(message(id, "assistant", now, [
                ["type": "text", "text": paragraphs.joined(separator: "\n\n") + "\n\n```go\n" + code + "\n```"],
                ["type": "tool-call", "tool_call_id": "varied-\(turn)", "tool_name": "execute", "args": ["command": "go test ./provisionerd -run Timeout\(turn)"]],
            ]))
            id += 1
            history.append(message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": "varied-\(turn)", "tool_name": "execute",
                "result": ["output": (0...(turn % 6 * 4)).map { "ok  \tprovisionerd/timeout\($0)\t0.\($0)2s" }.joined(separator: "\n"), "exit_code": 0],
            ]]))
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: String(format: "6f1c2a0e-0000-4000-8000-%012d", 10), service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    /// A hundred turns of mixed Markdown (headings, lists, inline code, a
    /// code block) with a command card each, in one page, for measuring how
    /// a resize of the regular layout's detail pane rewraps a long chat.
    static func regularPerfModel() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(12, "Profile the provisioner queue", status: "waiting", ago: 30, now: now, extra: [:])
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(regularPerfHistory(now: now).reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: String(format: "6f1c2a0e-0000-4000-8000-%012d", 12), service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    /// The hundred turns of `regularPerfModel`, oldest first, with ids 1
    /// to 300.
    static func regularPerfHistory(now: Date) -> [[String: Any]] {
        let sentence = "The queue drains in **priority order**, but `acquireJob` holds the lock while it decodes the payload, so a slow decode stalls every runner behind it."
        var history: [[String: Any]] = []
        var id: Int64 = 0
        for turn in 1...100 {
            id += 1
            history.append(message(id, "user", now, [["type": "text", "text": "Turn \(turn): why does `acquireJob` stall under load? Check the lock scope."]]))
            id += 1
            let paragraphs = (0...(turn % 3)).map { _ in Array(repeating: sentence, count: turn % 2 + 1).joined(separator: " ") }
            let list = (1...(turn % 4 + 2)).map { "- Step \($0): move the decode out of the critical section and keep `jobs.Lock()` to the claim." }
            let code = (1...(turn % 5 * 2 + 3)).map { "    job\($0), err := q.claim(ctx, runnerID) // turn \(turn)" }.joined(separator: "\n")
            let markdown = "### Finding \(turn)\n\n" + paragraphs.joined(separator: "\n\n") + "\n\n" + list.joined(separator: "\n") + "\n\n```go\n" + code + "\n```"
            history.append(message(id, "assistant", now, [
                ["type": "text", "text": markdown],
                ["type": "tool-call", "tool_call_id": "perf-\(turn)", "tool_name": "execute", "args": ["command": "go test ./provisionerd -run Queue\(turn) -count=20"]],
            ]))
            id += 1
            history.append(message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": "perf-\(turn)", "tool_name": "execute",
                "result": ["output": (0...(turn % 4 * 3)).map { "ok  \tprovisionerd/queue\($0)\t0.\($0)4s" }.joined(separator: "\n"), "exit_code": 0],
            ]]))
        }
        return history
    }

    /// An agent run of 240 short command steps, each its own collapsed card
    /// row, paged 50 messages at a time like the web, for checking that a
    /// slow drag up through small rows and older pages tracks the finger.
    static func toolRunModel() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(11, "Set up the bun toolchain", status: "waiting", ago: 30, now: now, extra: [:])
        var history: [[String: Any]] = [message(1, "user", now, [["type": "text", "text": "Install bun and run the checks."]])]
        var id: Int64 = 1
        for step in 1...240 {
            id += 1
            history.append(message(id, "assistant", now, [[
                "type": "tool-call", "tool_call_id": "step-\(step)", "tool_name": "execute",
                "args": ["command": "export PATH=\"$HOME/tools/bun-1.3/bin:$PATH\" && bun run check:\(step)"],
            ]]))
            id += 1
            history.append(message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": "step-\(step)", "tool_name": "execute",
                "result": ["output": "", "exit_code": 0],
            ]]))
        }
        let all = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": history, "queued_messages": [], "has_more": false,
        ]).messages
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, limit in
                if beforeID != nil { try? await Task.sleep(for: .milliseconds(300)) }
                let older = all.filter { $0.id < (beforeID ?? .max) }
                let page = Array(older.suffix(limit))
                return ChatMessagesResponse(messages: page.reversed(), queuedMessages: [], hasMore: older.count > page.count)
            },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: String(format: "6f1c2a0e-0000-4000-8000-%012d", 11), service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    /// A running chat pinned at the bottom whose stream appends a text delta
    /// every 400 ms, under collapsed command cards with long output, for
    /// checking that toggling a card stops following and keeps its header
    /// in place.
    static func pinnedToggleModel() -> ConversationModel {
        let now = Date()
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 12)
        let chat = AgentsHarness.chat(12, "Profile the slow migration", status: "running", ago: 5, now: now, extra: [:])
        func entry(_ id: Int64, _ role: String, _ content: [[String: Any]]) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
        }
        var history: [[String: Any]] = [entry(1, "user", [["type": "text", "text": "Find out why migration 000312 takes minutes."]])]
        var id: Int64 = 1
        for step in 1...4 {
            let output = (1...60).map { "  step \(step) row \($0): ALTER TABLE workspace_builds took \($0 * 7) ms" }.joined(separator: "\n")
            id += 1
            history.append(entry(id, "assistant", [[
                "type": "tool-call", "tool_call_id": "pin-\(step)", "tool_name": "execute",
                "args": ["command": "psql -f migrations/000312_builds.up.sql --echo-all # pass \(step)"],
            ]]))
            id += 1
            history.append(entry(id, "tool", [[
                "type": "tool-result", "tool_call_id": "pin-\(step)", "tool_name": "execute",
                "result": ["output": output, "exit_code": 0],
            ]]))
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        func frame(_ events: [[String: Any]]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        }
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        let words = "The slow part is the index rebuild on workspace_builds, which rewrites every row before the new column gets its default. ".split(separator: " ")
        let deltas = (0..<400).map { n in
            frame([["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant", "part": ["type": "text", "text": String(words[n % words.count]) + (n % 24 == 23 ? "\n\n" : " ")],
            ]]])
        }
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in
                beforeID == nil ? page : empty
            },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task {
                        for delta in deltas {
                            try? await Task.sleep(for: .milliseconds(400))
                            continuation.yield(.frame(.text(delta)))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    /// A captured chat replayed from `chat.json` and `page-N.json` in the
    /// directory named by the `CODER_FIXTURE_DIR` launch environment
    /// variable, paged 50 messages at a time. Captures of real chats stay
    /// out of the repository.
    static func fixtureModel() -> ConversationModel? {
        guard let directory = ProcessInfo.processInfo.environment["CODER_FIXTURE_DIR"] else { return nil }
        let base = URL(fileURLWithPath: directory)
        guard let chatData = try? Data(contentsOf: base.appendingPathComponent("chat.json")),
              let chat = try? WireJSON.decoder.decode(Chat.self, from: chatData) else { return nil }
        var messages: [ChatMessage] = []
        var number = 1
        while let data = try? Data(contentsOf: base.appendingPathComponent("page-\(number).json")),
              let page = try? WireJSON.decoder.decode(ChatMessagesResponse.self, from: data) {
            messages += page.messages
            number += 1
        }
        let all = messages.sorted { $0.id < $1.id }
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, limit in
                if beforeID != nil { try? await Task.sleep(for: .milliseconds(300)) }
                let older = all.filter { $0.id < (beforeID ?? .max) }
                let page = Array(older.suffix(limit))
                return ChatMessagesResponse(messages: page.reversed(), queuedMessages: [], hasMore: older.count > page.count)
            },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func message(_ id: Int64, _ role: String, _ now: Date, _ content: [[String: Any]]) -> [String: Any] {
        ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
    }

    /// Ten call and result pairs 150 ms apart, then a new prompt after ten
    /// seconds and its answer.
    private static func burstFrames(startID: Int64, now: Date) -> [(Int, String)] {
        var frames: [(Int, String)] = []
        var id = startID
        func frame(_ delay: Int, _ message: [String: Any]) {
            let events: [[String: Any]] = [["type": "message", "chat_id": chatID, "message": message]]
            let data = try! JSONSerialization.data(withJSONObject: events)
            frames.append((delay, String(decoding: data, as: UTF8.self)))
        }
        for n in 1...10 {
            frame(150, message(id, "assistant", now, [[
                "type": "tool-call", "tool_call_id": "burst-\(n)", "tool_name": "execute",
                "args": ["command": "go test ./provisionerd -run Case\(n) -count=50"],
            ]]))
            id += 1
            frame(150, message(id, "tool", now, [[
                "type": "tool-result", "tool_call_id": "burst-\(n)", "tool_name": "execute",
                "result": ["output": "ok  \tprovisionerd\t1.\(n)2s", "exit_code": 0],
            ]]))
            id += 1
        }
        frame(10_000, message(id, "user", now, [["type": "text", "text": "Now check the logs for warnings."]]))
        id += 1
        frame(1_000, message(id, "assistant", now, [["type": "text", "text": "No warnings in the last ten runs."]]))
        return frames
    }
}
#endif
