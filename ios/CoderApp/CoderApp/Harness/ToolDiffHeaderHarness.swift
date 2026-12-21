#if DEBUG
import ConversationFeature
import Foundation
import SwiftUI

/// A single-file edit (collapsed, the card header names the file) and a
/// two-file edit whose diff boxes carry the web's file header with the "M"
/// change letter (`DiffFileHeader.tsx`).
@MainActor
enum ToolDiffHeaderHarness {
    nonisolated static let screenIDs = ["Debug-ToolDiffHeaders"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        let n = 57
        let chat = AgentsHarness.chat(n, "Replace sleeps with the fake clock", status: "waiting", ago: 3, now: now, extra: [:])
        let model = ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Use the fake clock in the heartbeat tests."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                edit("single", [("agent/heartbeat.go", "interval := 5 * time.Second", "interval := cfg.HeartbeatInterval")]),
                done("single"),
                edit("multi", [
                    ("agent/heartbeat_test.go", "time.Sleep(50 * time.Millisecond)", "clock.Advance(interval).MustWait(ctx)"),
                    ("agent/reaper_test.go", "time.Sleep(time.Second)\nrequire.True(t, reaped)", "clock.Advance(time.Second).MustWait(ctx)\nrequire.True(t, reaped)"),
                ]),
                done("multi"),
                ["type": "text", "text": "Both tests now advance the clock instead of sleeping."],
            ]),
        ])
        return AnyView(HarnessConversation(model: model))
    }

    private static func done(_ id: String) -> [String: Any] {
        ["type": "tool-result", "tool_call_id": id, "tool_name": "edit_files", "result": ["ok": true]]
    }

    private static func edit(_ id: String, _ files: [(path: String, search: String, replace: String)]) -> [String: Any] {
        [
            "type": "tool-call", "tool_call_id": id, "tool_name": "edit_files",
            "args": ["files": files.map { ["path": $0.path, "edits": [["search": $0.search, "replace": $0.replace]]] }],
        ]
    }
}
#endif
