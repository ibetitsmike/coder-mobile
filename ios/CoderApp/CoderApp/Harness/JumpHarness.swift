#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Three prompts with replies longer than a screen, so each bubble's jump
/// actions have somewhere to go.
@MainActor
enum JumpHarness {
    nonisolated static let screenIDs = ["Debug-JumpUserMessages"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(HarnessConversation(model: model(), composer: { ConversationHarness.composer(for: $0) }))
    }

    private static let prompts = [
        "Why does the provisioner suite time out on CI?",
        "Can you make the retry backoff configurable?",
        "Open a PR with the fix.",
    ]

    private static func reply(_ turn: Int) -> String {
        (1...6).map { paragraph in
            "Step \(paragraph) of turn \(turn + 1). The provisioner waits for the agent to report ready, "
                + "then streams logs until the job settles. On CI the runner is slower, so the wait "
                + "crosses the deadline before the first log line arrives."
        }.joined(separator: "\n\n")
    }

    private static func model() -> ConversationModel {
        let now = Date()
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 15)
        let chat = AgentsHarness.chat(15, "Fix the provisioner timeout", status: "waiting", ago: 3, now: now, extra: [:])
        func entry(_ id: Int64, _ role: String, _ text: String) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": [["type": "text", "text": text]]]
        }
        var history: [[String: Any]] = []
        for (turn, prompt) in prompts.enumerated() {
            history.append(entry(Int64(turn * 2 + 1), "user", prompt))
            history.append(entry(Int64(turn * 2 + 2), "assistant", reply(turn)))
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}
#endif
