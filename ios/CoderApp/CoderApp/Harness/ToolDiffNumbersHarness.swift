#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Tool card diffs with line numbers, always expanded: a `write_file`
/// numbered from 1 and an `edit_files` whose server diff starts at line 52,
/// each with a line long enough to wrap. `-Long` is a 1000-line
/// `write_file` between two messages, for layout time and scrolling.
@MainActor
enum ToolDiffNumbersHarness {
    nonisolated static let screenIDs = ["Debug-ToolDiffNumbers", "Debug-ToolDiffNumbers-Long"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        let n = 58
        let chat = AgentsHarness.chat(n, "Number the tool diffs", status: "waiting", ago: 2, now: now, extra: [:])
        let assistant: [[String: Any]]
        if id.hasSuffix("-Long") {
            let content = (1...1000).map { "line \($0): value := compute(\($0), \"heartbeat\")" }.joined(separator: "\n")
            assistant = [write("long", "agent/generated.go", content), done("long", "write_file"),
                         ["type": "text", "text": "Wrote the generated table."]]
        } else {
            assistant = [
                write("write", "agent/clock.go", writeContent), done("write", "write_file"),
                edit("edit"),
                ["type": "tool-result", "tool_call_id": "edit", "tool_name": "edit_files",
                 "result": ["files": [["path": "agent/heartbeat_test.go", "diff": editDiff]]]],
            ]
        }
        let history = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Add a clock and use it in the heartbeat test."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, assistant),
            ToolMediaHarness.message(n, 3, "user", now, -40, [["type": "text", "text": "Thanks, that reads well."]]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        let cache = QueryCache()
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in
            UserPreferenceSettings(
                thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .alwaysExpanded,
                collapseAssistantSteps: false, agentChatSendShortcut: .enter
            )
        }
        return AnyView(HarnessConversation(model: ConversationModel(chatID: chat.id, service: service, cache: cache, registry: ChatStoreRegistry())))
    }

    private static func write(_ id: String, _ path: String, _ content: String) -> [String: Any] {
        ["type": "tool-call", "tool_call_id": id, "tool_name": "write_file", "args": ["path": path, "content": content]]
    }

    private static func edit(_ id: String) -> [String: Any] {
        [
            "type": "tool-call", "tool_call_id": id, "tool_name": "edit_files",
            "args": ["files": [["path": "agent/heartbeat_test.go", "edits": [["search": "time.Sleep(50 * time.Millisecond)", "replace": "clock.Advance(interval).MustWait(ctx)"]]]]],
        ]
    }

    private static func done(_ id: String, _ tool: String) -> [String: Any] {
        ["type": "tool-result", "tool_call_id": id, "tool_name": tool, "result": ["ok": true]]
    }

    private static let writeContent = """
    package agent

    // Clock is the time source the heartbeat loop reads, so tests can replace it with a mock and advance it by hand.
    type Clock interface {
    \tNow() time.Time
    }
    """

    private static let editDiff = """
    --- a/agent/heartbeat_test.go
    +++ b/agent/heartbeat_test.go
    @@ -52,4 +52,4 @@ func TestHeartbeat(t *testing.T) {
     \ta.Start(ctx)
    -\ttime.Sleep(50 * time.Millisecond)
    +\tclock.Advance(interval).MustWait(ctx) // advance exactly one interval and wait for the tick to be handled
     \trequire.Equal(t, 1, a.heartbeats())
     }
    """
}
#endif
