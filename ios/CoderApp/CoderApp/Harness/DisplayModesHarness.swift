#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// The reader's display preferences in one chat: a finished turn with a
/// thinking block, a shell card and a diff card, then a thinking block that
/// keeps streaming. `-Auto` is the web's defaults; `-Preview` caps the
/// streaming block; `-AlwaysExpanded` and `-AlwaysCollapsed` set all three
/// modes.
@MainActor
enum DisplayModesHarness {
    nonisolated static let screenIDs = [
        "Debug-DisplayModes-Auto", "Debug-DisplayModes-Preview",
        "Debug-DisplayModes-AlwaysExpanded", "Debug-DisplayModes-AlwaysCollapsed",
    ]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let preferences: UserPreferenceSettings = switch id {
        case "Debug-DisplayModes-Preview": settings(thinking: .preview, shell: .alwaysCollapsed, diff: .auto)
        case "Debug-DisplayModes-AlwaysExpanded": settings(thinking: .alwaysExpanded, shell: .alwaysExpanded, diff: .alwaysExpanded)
        case "Debug-DisplayModes-AlwaysCollapsed": settings(thinking: .alwaysCollapsed, shell: .alwaysCollapsed, diff: .alwaysCollapsed)
        default: settings(thinking: .auto, shell: .alwaysCollapsed, diff: .auto)
        }
        return AnyView(HarnessConversation(model: model(preferences)))
    }

    private static func settings(thinking: ThinkingDisplayMode, shell: AgentDisplayMode, diff: AgentDisplayMode) -> UserPreferenceSettings {
        UserPreferenceSettings(
            thinkingDisplayMode: thinking, shellToolDisplayMode: shell, codeDiffDisplayMode: diff,
            collapseAssistantSteps: false, agentChatSendShortcut: .enter
        )
    }

    private static func model(_ preferences: UserPreferenceSettings) -> ConversationModel {
        let now = Date()
        let n = 61
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", n)
        let chat = AgentsHarness.chat(n, "Fix the flaky heartbeat test", status: "running", ago: 1, now: now, extra: [:])
        let history: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "TestHeartbeat fails on CI about once a day. Find out why."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -110, [
                [
                    "type": "reasoning", "text": finishedThinking,
                    "created_at": AgentsHarness.stamp(now.addingTimeInterval(-118)),
                    "completed_at": AgentsHarness.stamp(now.addingTimeInterval(-111)),
                ],
                ["type": "text", "text": "Running the test in a loop to catch the failure."],
                [
                    "type": "tool-call", "tool_call_id": "toolu_modes_run", "tool_name": "execute",
                    "args": ["command": "go test ./agent -run TestHeartbeat -count=100"],
                ],
            ]),
            ToolMediaHarness.message(n, 3, "tool", now, -90, [[
                "type": "tool-result", "tool_call_id": "toolu_modes_run", "tool_name": "execute",
                "result": [
                    "output": "--- FAIL: TestHeartbeat (0.12s)\n    heartbeat_test.go:58: heartbeat not sent within 50ms\nFAIL",
                    "exit_code": 1,
                ],
            ]]),
            ToolMediaHarness.message(n, 4, "assistant", now, -80, [[
                "type": "tool-call", "tool_call_id": "toolu_modes_edit", "tool_name": "edit_files",
                "args": ["files": [[
                    "path": "agent/heartbeat_test.go",
                    "edits": [["search": "time.Sleep(50 * time.Millisecond)", "replace": "clock.Advance(interval).MustWait(ctx)"]],
                ]]],
            ]]),
            ToolMediaHarness.message(n, 5, "tool", now, -79, [[
                "type": "tool-result", "tool_call_id": "toolu_modes_edit", "tool_name": "edit_files",
                "result": ["files": [["path": "agent/heartbeat_test.go", "diff": diff]]],
            ]]),
            ToolMediaHarness.message(n, 6, "user", now, -40, [["type": "text", "text": "Does anything else sleep like that?"]]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        func frame(_ events: [[String: Any]]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        }
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        let chunks = streamingThinking.split(separator: " ", omittingEmptySubsequences: false).enumerated().map { index, word in
            frame([["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant", "part": ["type": "reasoning", "text": (index == 0 ? "" : " ") + word],
            ]]])
        }
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task {
                        for chunk in chunks {
                            try? await Task.sleep(for: .milliseconds(40))
                            continuation.yield(.frame(.text(chunk)))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        let cache = QueryCache()
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences }
        return ConversationModel(chatID: chatID, service: service, cache: cache, registry: ChatStoreRegistry())
    }

    private static let finishedThinking = """
    **Checking the heartbeat timing**

    The test sleeps for 50ms and then expects a heartbeat. On a loaded CI runner the ticker can fire late, \
    so the assertion races the goroutine. A fake clock would make the wait exact.
    """

    private static let streamingThinking = """
    Searching the agent package for other tests that sleep before an assertion. The reconnect test waits 100ms \
    for the backoff, the metadata test waits for a script to run, and the stats test waits for a report. Each \
    of them races a goroutine the same way. The reconnect and stats tests already take a clock, so they can \
    advance it. The metadata test runs a real script, so it needs a channel that the script runner closes \
    when the script finishes, and the test can wait on that instead of the sleep.
    """

    private static let diff = """
    --- a/agent/heartbeat_test.go
    +++ b/agent/heartbeat_test.go
    @@ -52,9 +52,10 @@ func TestHeartbeat(t *testing.T) {
     \tctx := testutil.Context(t, testutil.WaitShort)
    -\ta := newAgent(t)
    +\tclock := quartz.NewMock(t)
    +\ta := newAgent(t, withClock(clock))
     \ta.Start(ctx)
    -\ttime.Sleep(50 * time.Millisecond)
    +\tclock.Advance(interval).MustWait(ctx)
     \trequire.Equal(t, 1, a.heartbeats())
     }
    """
}
#endif
