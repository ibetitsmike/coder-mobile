#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Nested bash calls become interactive cards without network access.
/// Question is a blocking database question, Async keeps it open while the
/// turn continues, Secret asks for a registry token, and Plan proposes PLAN.md.
@MainActor
enum NestedQuestionsHarness {
    nonisolated static let screenIDs = ["Debug-Nested-Question", "Debug-Nested-Async", "Debug-Nested-Secret", "Debug-Nested-Plan"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let isPlan = id == "Debug-Nested-Plan"
        let isAsync = id == "Debug-Nested-Async"
        let isSecret = id == "Debug-Nested-Secret"
        let now = Date()
        let n = 56
        let chat = AgentsHarness.chat(n, "Add storage to the service", status: isAsync ? "running" : "waiting", ago: 60, now: now, extra: [:])
        let question: [String: Any] = isSecret ? [
            "header": "Registry", "question": "Paste the registry token.", "options": [], "secret": true,
        ] : [
            "header": "Database", "question": "Which database should the service use?",
            "options": [["label": "Use Postgres"], ["label": "Use SQLite"]],
        ]
        let plan = "# Add storage to the service\n\n1. Create a volume.\n2. Configure the database."
        let input: [String: Any] = isPlan ? ["path": "PLAN.md"] : ["questions": [question]]
        var result: [String: Any] = isPlan ? ["content": plan] : ["questions": [question]]
        if isAsync { result["async"] = true }
        let tool = isPlan ? "propose_plan" : "ask_user_question"
        let command = "coder tool \(tool) --json '\(json(input))'"
        let description = isPlan ? "Propose the plan" : "Ask about the database"
        var history: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Add storage to the service"]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "text", "text": "I looked at the service and need one decision."],
                ["type": "tool-call", "tool_call_id": "call-bash", "tool_name": "bash",
                 "args": ["command": command, "description": description]],
            ]),
            ToolMediaHarness.message(n, 3, "tool", now, -90, [[
                "type": "tool-result", "tool_call_id": "call-bash", "tool_name": "bash", "result": result,
            ]]),
        ]
        if isAsync {
            history.append(contentsOf: [
                ToolMediaHarness.message(n, 4, "user", now, -40, [["type": "text", "text": "Also add a health check."]]),
                ToolMediaHarness.message(n, 5, "assistant", now, -30, [[
                    "type": "text", "text": "I added the health check and go on with the tests.",
                ]]),
            ])
        }
        let call: [String: Any] = [
            "key": [
                "organization_id": AgentsHarness.organizationID, "chat_id": chat.id, "assistant_message_id": 2,
                "provider_call_id": "call-bash", "request_id": "00000000-0000-4000-8000-000000000001",
            ],
            "tool_id": "builtin:\(tool)", "state": "completed", "seq": 2, "input": input,
            "result": ["status": "completed", "content": [["type": "text", "text": json(result)]]],
            "created_at": AgentsHarness.stamp(now.addingTimeInterval(-95)),
        ]
        let snapshot = AgentsHarness.decode(ChatNestedCallSnapshot.self, ["calls": [call]])
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            fetchNestedCalls: { _ in snapshot }
        )
        let model = ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
        return AnyView(HarnessConversation(
            model: model,
            composer: { ConversationHarness.composer(for: $0, chat: chat) },
            workspaceName: "service"
        ))
    }

    private static func json(_ object: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
}
#endif
