#if DEBUG
import ConversationFeature
import Foundation
import SwiftUI

/// An ACP session spawned once and then messaged and waited on: the later
/// cards keep the spawn's display name and prompt (`ACPContext.tsx`), with
/// the sample session from `testHelpers/acp.ts`.
@MainActor
enum ACPSessionsHarness {
    nonisolated static let screenIDs = ["Debug-ACPSessionLabels"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        let n = 56
        let chat = AgentsHarness.chat(n, "Fix the failing unit tests", status: "running", ago: 2, now: now, extra: [:])
        let session: [String: Any] = [
            "harness_id": "claude-code",
            "session_id": "native/id?x=1 &雪",
            "working_directory": "/home/coder/project",
        ]
        let model = ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Ask Claude Code why the unit tests fail."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "tool-call", "tool_call_id": "acp-spawn", "tool_name": "acp_spawn_agent", "args": [
                    "agent": ["harness_id": "claude-code"],
                    "working_directory": "/home/coder/project",
                    "prompt": "Find why the unit tests are failing.",
                ]],
                ["type": "tool-result", "tool_call_id": "acp-spawn", "tool_name": "acp_spawn_agent", "result": session.merging([
                    "harness_display_name": "Claude Code",
                    "status": "running",
                ]) { $1 }],
                ["type": "tool-call", "tool_call_id": "acp-message", "tool_name": "acp_message_agent", "args": session.merging([
                    "message": "Also run the linter.",
                ]) { $1 }],
                ["type": "tool-result", "tool_call_id": "acp-message", "tool_name": "acp_message_agent", "result": session],
                ["type": "tool-call", "tool_call_id": "acp-wait", "tool_name": "acp_wait_agent", "args": session],
            ]),
        ])
        return AnyView(HarnessConversation(model: model))
    }
}
#endif
