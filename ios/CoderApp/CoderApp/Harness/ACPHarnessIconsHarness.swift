#if DEBUG
import ConversationFeature
import Foundation
import SwiftUI

/// Every known ACP client's header icon (`acpHarnessIcon.ts`), seven per
/// screen in the web's order, then the bot symbol for an unknown client, and
/// a shell card for comparison.
@MainActor
enum ACPHarnessIconsHarness {
    nonisolated static let screenIDs = ["Debug-ACPHarnessIcons", "Debug-ACPHarnessIcons-2", "Debug-ACPHarnessIcons-3"]

    private static let clients: [(id: String, name: String)] = [
        ("claude-code", "Claude Code"),
        ("codex", "Codex"),
        ("gemini", "Gemini CLI"),
        ("copilot", "GitHub Copilot"),
        ("opencode", "OpenCode"),
        ("goose", "Goose"),
        ("amp", "Amp"),
        ("aider", "Aider"),
        ("cursor", "Cursor Agent"),
        ("kiro", "Kiro"),
        ("auggie", "Auggie"),
        ("crush", "Crush"),
        ("junie", "Junie"),
        ("kilo", "Kilo Code"),
        ("roo-code", "Roo Code"),
        ("amazon-q", "Amazon Q"),
        ("devin", "Devin"),
        ("pi", "pi"),
        ("windsurf", "Windsurf"),
        ("zed", "Zed"),
    ]

    static func screen(_ id: String) -> AnyView? {
        guard let page = screenIDs.firstIndex(of: id) else { return nil }
        let now = Date()
        let n = 57
        let chat = AgentsHarness.chat(n, "Compare the coding agents", status: "completed", ago: 2, now: now, extra: [:])
        var shown = Array(clients[page * 7 ..< min(page * 7 + 7, clients.count)])
        if page == 2 { shown.append(("custom-agent", "Workspace Assistant")) }
        var parts: [[String: Any]] = []
        for (index, client) in shown.enumerated() {
            let call = "acp-\(index)"
            parts.append(["type": "tool-call", "tool_call_id": call, "tool_name": "acp_interrupt_agent", "args": [
                "harness_id": client.id,
            ]])
            parts.append(["type": "tool-result", "tool_call_id": call, "tool_name": "acp_interrupt_agent", "result": [
                "harness_id": client.id,
                "harness_display_name": client.name,
            ]])
        }
        parts.append(["type": "tool-call", "tool_call_id": "shell", "tool_name": "execute", "args": ["command": "go test ./..."]])
        parts.append(["type": "tool-result", "tool_call_id": "shell", "tool_name": "execute", "result": ["output": "ok", "exit_code": 0]])
        let model = ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Stop every agent."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, parts),
        ])
        return AnyView(HarnessConversation(model: model))
    }
}
#endif
