#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import PanelFeature
import QueryCache
import SwiftUI

/// One file's hunks across lines 997 to 1000 and 9998 to 10002, with
/// tab-indented lines and a long token after the indentation: as an
/// `edit_files` tool card (`-Tool`), and in the Git panel unified
/// (`-Unified`) and split (`-Split`, for iPad).
@MainActor
enum DiffGutterHarness {
    nonisolated static let screenIDs = ["Debug-DiffGutter-Tool", "Debug-DiffGutter-Unified", "Debug-DiffGutter-Split"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        if id.hasSuffix("-Tool") { return tool() }
        let panel = PanelHarness.panel(diff: "diff --git a/agent/table.go b/agent/table.go\nindex 3b18e51..a9c2f04 100644\n" + hunks)
        if id.hasSuffix("-Split") { panel.git.setDiffStyle(.split) }
        return AnyView(GitChangeBadgesScreen(panel: panel, isInline: true))
    }

    private static func tool() -> AnyView {
        let now = Date()
        let n = 59
        let chat = AgentsHarness.chat(n, "Size the diff gutter", status: "waiting", ago: 2, now: now, extra: [:])
        let assistant: [[String: Any]] = [
            [
                "type": "tool-call", "tool_call_id": "edit", "tool_name": "edit_files",
                "args": ["files": [["path": "agent/table.go", "edits": [["search": "time.Sleep(50 * time.Millisecond)", "replace": "clock.Advance(interval).MustWait(ctx)"]]]]],
            ],
            [
                "type": "tool-result", "tool_call_id": "edit", "tool_name": "edit_files",
                "result": ["files": [["path": "agent/table.go", "diff": hunks]]],
            ],
        ]
        let history = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Use the fake clock in the table test."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, assistant),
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

    private static let hunks = """
    --- a/agent/table.go
    +++ b/agent/table.go
    @@ -997,4 +997,4 @@ func TestTable(t *testing.T) {
     \tcase 997:
    -\t\ttime.Sleep(50 * time.Millisecond)
    +\t\tclock.Advance(interval).MustWait(ctx)
     \tcase 999:
     \t\treturn
    @@ -9998,4 +9998,5 @@ func TestTable(t *testing.T) {
     \ta.Start(ctx)
    -\ttime.Sleep(50 * time.Millisecond)
    +\tclock.Advance(interval).MustWait(ctx) // advance exactly one interval and wait for the tick
    +\trequire.Equal(t, 1, a.heartbeats())
     \ta.Close()
     }

    """
}
#endif
