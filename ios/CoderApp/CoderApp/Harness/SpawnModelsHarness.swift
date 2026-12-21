#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Spawn rows that name the sub-agent's model (`SubagentTool.tsx:86-104`):
/// one with a reasoning effort, one whose model has no effort settings, one
/// whose model lookup fails, and one with a long model name.
@MainActor
enum SpawnModelsHarness {
    nonisolated static let screenIDs = ["Debug-SpawnModels"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(HarnessConversation(model: model()))
    }

    private static let sonnetID = "5a3c1f9e-0000-4000-8000-0000000005a1"
    private static let gptID = "5a3c1f9e-0000-4000-8000-0000000005a2"
    private static let deletedID = "5a3c1f9e-0000-4000-8000-0000000005a3"
    private static let longID = "5a3c1f9e-0000-4000-8000-0000000005a4"

    private static func chatModel(_ id: String, _ model: String, _ displayName: String, effort: [String: Any]?) -> ChatModel {
        var json: [String: Any] = [
            "id": id, "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0", "ai_provider_id": "6f1c2a0e-0000-4000-8000-0000000000b0",
            "model": model, "display_name": displayName, "enabled": true, "is_default": false,
            "context_limit": 200_000, "compression_threshold": 70,
            "created_at": "2026-11-01T00:00:00Z", "updated_at": "2026-11-01T00:00:00Z",
        ]
        if let effort { json["model_config"] = ["reasoning_effort": effort] }
        return AgentsHarness.decode(ChatModel.self, json)
    }

    private static func spawn(
        _ n: Int, _ index: Int64, _ now: Date, _ ago: TimeInterval,
        id: String, title: String, modelID: String, effort: String?
    ) -> [[String: Any]] {
        var args: [String: Any] = ["prompt": "Look into \(title.lowercased()).", "title": title, "model_config_id": modelID]
        if let effort { args["reasoning_effort"] = effort }
        let childID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 900 + index)
        return [
            ToolMediaHarness.message(n, index, "assistant", now, ago, [[
                "type": "tool-call", "tool_call_id": id, "tool_name": "spawn_agent", "args": args,
            ]]),
            ToolMediaHarness.message(n, index + 1, "tool", now, ago + 1, [[
                "type": "tool-result", "tool_call_id": id, "tool_name": "spawn_agent",
                "result": ["chat_id": childID, "title": title, "status": "pending"],
            ]]),
        ]
    }

    private static func model() -> ConversationModel {
        let now = Date()
        let n = 62
        let chat = AgentsHarness.chat(n, "Split the flaky test hunt", status: "waiting", ago: 1, now: now, extra: [:])
        var history: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -200, [[
                "type": "text", "text": "Hand the four flaky tests to sub-agents, one each.",
            ]]),
        ]
        history += spawn(n, 2, now, -190, id: "toolu_spawn_1", title: "Heartbeat test", modelID: sonnetID, effort: "high")
        history += spawn(n, 4, now, -180, id: "toolu_spawn_2", title: "Reconnect test", modelID: gptID, effort: "high")
        history += spawn(n, 6, now, -170, id: "toolu_spawn_3", title: "Metadata test", modelID: deletedID, effort: "low")
        history += spawn(n, 8, now, -160, id: "toolu_spawn_4", title: "Stats test", modelID: longID, effort: nil)
        history.append(ToolMediaHarness.message(n, 10, "assistant", now, -150, [[
            "type": "text", "text": "Four sub-agents are on it.",
        ]]))
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let models = [
            sonnetID: chatModel(sonnetID, "claude-sonnet-4-6", "Claude Sonnet 4.6", effort: ["default": "medium", "max": "high"]),
            gptID: chatModel(gptID, "gpt-4.1", "GPT-4.1", effort: nil),
            longID: chatModel(
                longID, "claude-opus-4-6", "Claude Opus 4.6 with extended context on Amazon Bedrock us-east-1",
                effort: ["default": "xhigh"]
            ),
        ]
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            getChatModel: { _, modelID in
                guard let model = models[modelID] else { throw URLError(.fileDoesNotExist) }
                return model
            }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}
#endif
