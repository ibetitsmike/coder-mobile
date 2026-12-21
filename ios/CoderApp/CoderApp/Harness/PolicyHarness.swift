#if DEBUG
import ConversationFeature
import Foundation
import SwiftUI

/// Tool calls a lifecycle hook rewrote (`hook_rewritten`), with the
/// "Modified by policy" badge (`ToolCall.tsx:58-83`).
@MainActor
enum PolicyHarness {
    nonisolated static let screenIDs = ["Debug-Tool-PolicyRewritten", "Debug-Tool-PolicyQuestion"]

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-Tool-PolicyRewritten": AnyView(HarnessConversation(model: model(withQuestion: false)))
        case "Debug-Tool-PolicyQuestion": AnyView(HarnessConversation(model: model(withQuestion: true)))
        default: nil
        }
    }

    /// A rewritten command, a normal one and a read group with one of its two
    /// files rewritten; or, with the question, a rewritten question whose card
    /// has no header.
    private static func model(withQuestion: Bool) -> ConversationModel {
        let now = Date()
        let n = 53
        let chat = AgentsHarness.chat(n, "Clean up the build cache", status: "waiting", ago: 10, now: now, extra: [:])
        let question: [[String: Any]] = [[
            "header": "Question",
            "question": "Delete the cache for every branch?",
            "options": [
                ["label": "Only this branch", "description": "Keeps the other caches warm"],
                ["label": "Every branch", "description": "Frees the most space"],
            ],
        ]]
        let steps: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -300, [["type": "text", "text": "The build cache is full. Clean it up."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -290, [[
                "type": "tool-call", "tool_call_id": "rm1", "tool_name": "execute",
                "args": ["command": "rm -rf --interactive=never .cache/build"], "hook_rewritten": true,
            ]]),
            ToolMediaHarness.message(n, 3, "tool", now, -288, [[
                "type": "tool-result", "tool_call_id": "rm1", "tool_name": "execute",
                "result": ["output": "", "exit_code": 0],
            ]]),
            ToolMediaHarness.message(n, 4, "assistant", now, -280, [[
                "type": "tool-call", "tool_call_id": "du1", "tool_name": "execute", "args": ["command": "du -sh .cache"],
            ]]),
            ToolMediaHarness.message(n, 5, "tool", now, -278, [[
                "type": "tool-result", "tool_call_id": "du1", "tool_name": "execute",
                "result": ["output": "1.2G\t.cache", "exit_code": 0],
            ]]),
            ToolMediaHarness.message(n, 6, "assistant", now, -270, [
                ["type": "tool-call", "tool_call_id": "rf1", "tool_name": "read_file", "args": ["path": "/repo/Makefile"]],
                [
                    "type": "tool-call", "tool_call_id": "rf2", "tool_name": "read_file",
                    "args": ["path": "/repo/.cache/config.json"], "hook_rewritten": true,
                ],
            ]),
            ToolMediaHarness.message(n, 7, "tool", now, -268, [
                ["type": "tool-result", "tool_call_id": "rf1", "tool_name": "read_file", "result": ["content": "build:\n\tgo build ./..."]],
                ["type": "tool-result", "tool_call_id": "rf2", "tool_name": "read_file", "result": ["content": "{\"max_size\": \"2G\"}"]],
            ]),
        ]
        let ask: [[String: Any]] = [
            ToolMediaHarness.message(n, 8, "assistant", now, -260, [
                ["type": "text", "text": "The cache for this branch is gone. One choice is yours."],
                [
                    "type": "tool-call", "tool_call_id": "ask1", "tool_name": "ask_user_question",
                    "args": ["questions": question], "hook_rewritten": true,
                ],
            ]),
            ToolMediaHarness.message(n, 9, "tool", now, -258, [[
                "type": "tool-result", "tool_call_id": "ask1", "tool_name": "ask_user_question",
                "result": ["questions": question],
            ]]),
        ]
        return ToolMediaHarness.model(n, chat, withQuestion ? [steps[0]] + ask : steps)
    }
}
#endif
