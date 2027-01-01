#if DEBUG
import CoderAPI
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// The agent asks for an existing workspace: one of someone else, one of the user with a long name, and one the server attached at once.
@MainActor
enum WorkspaceRequestHarness {
    nonisolated static let screenIDs = ["Debug-Workspace-Request", "Debug-Workspace-Request-Own", "Debug-Workspace-Request-Attached"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let isOwn = id == "Debug-Workspace-Request-Own"
        let now = Date()
        let n = 57
        let chat = AgentsHarness.chat(n, "Check the payment service", status: "waiting", ago: 60, now: now, extra: [:])
        let workspace: [String: Any] = [
            "id": AgentsHarness.workspaceID, "owner": isOwn ? "jordan" : "sam", "shared": !isOwn, "template": "docker", "status": "running",
            "name": isOwn ? "payment-service-integration-tests" : "payments",
        ]
        let outcome = id == "Debug-Workspace-Request-Attached" ? "attached" : "waiting"
        let page = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [
            ToolMediaHarness.message(n, 3, "tool", now, -90, [[
                "type": "tool-result", "tool_call_id": "ask", "tool_name": "request_workspace",
                "result": ["workspace": workspace, "outcome": outcome],
            ]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "text", "text": "The payment service already runs in a workspace, so I ask to use it."],
                ["type": "tool-call", "tool_call_id": "ask", "tool_name": "request_workspace", "args": ["workspace": "payments"]],
            ]),
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Check why the payment service is slow."]]),
        ], "queued_messages": [], "has_more": false])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let request = AgentsHarness.decode(ChatWorkspaceRequest.self, ["tool_call_id": "ask", "workspace": workspace])
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
                streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
            ),
            cache: QueryCache(), registry: ChatStoreRegistry()
        )
        return AnyView(HarnessConversation(
            model: model,
            composer: {
                ConversationHarness.composer(for: $0, chat: chat, workspaceRequest: request, answerWorkspaceRequest: { answer in
                    try await Task.sleep(for: .seconds(1))
                    // Decline shows a refused answer.
                    if !answer.approve { throw URLError(.timedOut) }
                })
            },
            workspaceName: "payments"
        ))
    }
}
#endif
