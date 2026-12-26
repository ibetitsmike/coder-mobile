#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Screen 11: an idle chat whose last step is a question
/// (`handoff/design/html/Agents-NeedsInput.html`).
@MainActor
enum NeedsInputHarness {
    static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 3)

    /// `expandsSteps` opens the working block (`Agents-NeedsInput-Steps`).
    /// `besideCalls` asks the question in the message that also thinks and
    /// calls other tools (`Debug-QuestionBesideCalls`). `asksAgain` asks a
    /// second question 20 seconds later (`Debug-QuestionsGathered`).
    static func view(expandsSteps: Bool = false, streaming: Bool = false, besideCalls: Bool = false, asksAgain: Bool = false) -> HarnessConversation {
        let now = Date()
        let chat = AgentsHarness.chat(
            3, "Migrate auth callbacks to OIDC", status: streaming ? "running" : "waiting", ago: 60, now: now, extra: [:]
        )
        let laterQuestion = laterQuestionFrame(now: now)
        let frame = streaming ? ConversationHarness.runningToolFrame(chatID: chatID) : nil
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(messages(now: now, streaming: streaming, besideCalls: besideCalls).reversed()),
            "queued_messages": [],
            "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in
                AsyncStream { stream in
                    stream.yield(.open)
                    if let frame { stream.yield(.frame(.text(frame))) }
                    guard asksAgain else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(20))
                        stream.yield(.frame(.text(laterQuestion)))
                    }
                }
            }
        )
        // The design folds the agent's steps (docs/07 section 4.4).
        let cache = QueryCache()
        let model = ConversationModel(chatID: chatID, service: service, cache: cache, registry: ChatStoreRegistry())
        model.harnessExpandsBlocks = expandsSteps
        return HarnessConversation(
            model: model,
            composer: { ConversationHarness.composer(for: $0, chat: chat) },
            workspaceName: "auth-migration"
        )
    }

    private static func laterQuestionFrame(now: Date) -> String {
        let questions: [[String: Any]] = [[
            "header": "Testing", "question": "Which checks should I run?",
            "options": [["label": "Run the unit tests", "description": "Check the callback handler"], ["label": "Run everything", "description": ""]],
        ]]
        let call: [String: Any] = ["type": "tool-call", "tool_call_id": "later_ask", "tool_name": "ask_user_question", "args": ["questions": questions]]
        let result: [String: Any] = ["type": "tool-result", "tool_call_id": "later_ask", "tool_name": "ask_user_question", "result": [:] as [String: Any]]
        let events = [(Int64(34), "assistant", call), (35, "tool", result)].map { id, role, part -> [String: Any] in
            ["type": "message", "chat_id": chatID, "message": [
                "id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": [part],
            ] as [String: Any]]
        }
        return String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
    }

    private static func messages(now: Date, streaming: Bool, besideCalls: Bool) -> [[String: Any]] {
        let start = now.addingTimeInterval(-600)
        func at(_ seconds: TimeInterval) -> String { AgentsHarness.stamp(start.addingTimeInterval(seconds)) }
        func message(_ id: Int64, _ role: String, _ seconds: TimeInterval, _ content: [[String: Any]]) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": at(seconds), "role": role, "content": content]
        }
        let plan = "# Migrate auth callbacks to OIDC\n\n1. Add the OIDC callback handler.\n2. Move the session exchange into it.\n3. Update the tests."
        var questions: [[String: Any]] = [[
            "header": "Question",
            "question": "Keep the legacy callback route?\nTwo external integrations still call /api/v2/users/oauth2/callback.",
            "options": [
                ["label": "Keep it and redirect", "description": "Old route forwards to the new handler"],
                ["label": "Remove it in this pull request", "description": "Breaks both integrations until they update"],
            ],
        ]]
        if streaming {
            questions.append([
                "header": "Testing", "question": "Which checks should I run?",
                "options": [["label": "Run the unit tests", "description": "Check the callback handler"]],
            ])
        }
        // 14 steps between the plan and the question, as in the design.
        let commands = [
            "go test ./coderd/oauth2/...", "make gen", "go test ./coderd/oidc/...", "go vet ./coderd/...",
            "go test ./enterprise/coderd/...", "golangci-lint run ./coderd/...", "go test ./coderd/oidc/... -run Callback",
        ]
        let files = [
            "coderd/userauth.go", "coderd/oidc/callback.go", "coderd/oidc/session.go", "coderd/oauth2.go",
            "coderd/userauth_test.go", "coderd/oidc/callback_test.go", "site/src/api/api.ts",
        ]
        var steps: [[String: Any]] = []
        for index in 0..<14 {
            let id = "toolu_harness_step_\(index)"
            let isCommand = index.isMultiple(of: 2)
            let name = isCommand ? "execute" : "read_file"
            let args: [String: Any] = isCommand ? ["command": commands[index / 2]] : ["path": files[index / 2]]
            let result: [String: Any] = isCommand ? ["output": "ok", "exit_code": 0] : ["content": "package coderd\n"]
            let callAt = 30 + TimeInterval(index) * 25
            let call: [String: Any] = [
                "type": "tool-call", "tool_call_id": id, "tool_name": name, "args": args, "created_at": at(callAt),
            ]
            let output: [String: Any] = [
                "type": "tool-result", "tool_call_id": id, "tool_name": name, "result": result, "created_at": at(callAt + 20),
            ]
            steps.append(message(Int64(4 + index * 2), "assistant", callAt, [call]))
            steps.append(message(Int64(5 + index * 2), "tool", callAt + 20, [output]))
        }
        let opening: [[String: Any]] = [
            message(1, "user", 0, [["type": "text", "text": "Plan the move of the OAuth2 callbacks to the new OIDC handler."]]),
            message(2, "assistant", 20, [[
                "type": "tool-call", "tool_call_id": "toolu_harness_plan", "tool_name": "propose_plan",
                "args": ["path": "PLAN.md"],
            ]]),
            message(3, "tool", 21, [[
                "type": "tool-result", "tool_call_id": "toolu_harness_plan", "tool_name": "propose_plan",
                "result": ["content": plan],
            ]]),
        ]
        let closing: [[String: Any]] = [
            message(32, "assistant", 400, [
                [
                    "type": "text",
                    "text": "The new OIDC handler is in place and the tests pass. One decision is yours before I open the pull request.",
                ],
                [
                    "type": "tool-call", "tool_call_id": "toolu_harness_ask", "tool_name": "ask_user_question",
                    "args": ["questions": questions],
                ],
            ]),
            message(33, "tool", 401, [[
                "type": "tool-result", "tool_call_id": "toolu_harness_ask", "tool_name": "ask_user_question",
                "result": ["questions": questions],
            ]]).merging(["usage": ["input_tokens": 116_000, "output_tokens": 6_000, "context_limit": 200_000]]) { $1 },
        ]
        guard besideCalls else { return opening + steps + closing }
        func call(_ id: String, _ name: String, _ args: [String: Any]) -> [String: Any] {
            ["type": "tool-call", "tool_call_id": id, "tool_name": name, "args": args, "created_at": at(401)]
        }
        func result(_ id: String, _ name: String, _ result: [String: Any]) -> [String: Any] {
            ["type": "tool-result", "tool_call_id": id, "tool_name": name, "result": result, "created_at": at(403)]
        }
        let asked: [[String: Any]] = [
            message(32, "assistant", 400, [
                ["type": "reasoning", "text": "**Checking who calls the old route**\n\nTwo integrations may still use it."],
                call("beside_run", "execute", ["command": "git grep oauth2/callback"]),
                call("beside_read", "read_file", ["path": "docs/oauth.md"]),
                call("beside_ask", "ask_user_question", ["questions": questions]),
            ]),
            message(33, "tool", 403, [
                result("beside_run", "execute", ["output": "2 matches", "exit_code": 0]),
                result("beside_read", "read_file", ["content": "# OAuth"]),
                result("beside_ask", "ask_user_question", ["questions": questions]),
            ]),
        ]
        return opening + steps + asked
    }
}
#endif
