#if DEBUG
import AgentsFeature
import CoderAPI
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// The open chat's read-only and error states (docs/07 section 11): an
/// archived chat, another owner's chat, a chat that is not found and one
/// that failed to load.
@MainActor
enum ReadOnlyHarness {
    nonisolated static let screenIDs = [
        "Debug-Chat-Archived", "Debug-Chat-ArchivedOther",
        "Debug-Chat-OtherOwner", "Debug-Chat-OtherOwner-NoName", "Debug-Chat-OtherOwner-Anonymous",
        "Debug-Chat-NotFound", "Debug-Chat-LoadFailed",
    ]

    private static let otherUserID = "6f1c2a0e-0000-4000-8000-000000000002"

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let cache = QueryCache()
        let model: ConversationModel
        switch id {
        case "Debug-Chat-Archived":
            model = conversation(cache: cache, extra: ["archived": true])
        case "Debug-Chat-ArchivedOther":
            model = conversation(cache: cache, extra: ["archived": true, "owner_id": otherUserID, "owner_name": "Jordan Lee"])
        case "Debug-Chat-OtherOwner":
            model = conversation(cache: cache, extra: [
                "owner_id": otherUserID, "owner_name": "Jordan Lee", "owner_username": "jordan", "plan_mode": "plan",
            ], queued: true)
        case "Debug-Chat-OtherOwner-NoName":
            model = conversation(cache: cache, extra: ["owner_id": otherUserID, "owner_name": "  ", "owner_username": "jordan"])
        case "Debug-Chat-OtherOwner-Anonymous":
            model = conversation(cache: cache, extra: ["owner_id": otherUserID])
        case "Debug-Chat-NotFound":
            model = failing(cache: cache, chat: APIError.http(
                status: 404, response: APIErrorResponse(message: "Resource not found or you do not have access to this resource"), body: nil
            ))
        default:
            model = failing(cache: cache, messages: APIError.http(
                status: 500,
                response: APIErrorResponse(message: "Internal error fetching chat messages.", detail: "pq: canceling statement due to statement timeout"),
                body: nil
            ))
        }
        return AnyView(HarnessConversation(
            model: model,
            actions: AgentsHarness.actions(cache: cache, updateDelay: .seconds(2))
        ))
    }

    private static func chat(extra: [String: Any]) -> Chat {
        AgentsHarness.chat(16, "Add a workspace quota endpoint", status: "waiting", ago: 600, now: Date(), extra: extra)
    }

    private static func page(chatID: String, queued: Bool) -> ChatMessagesResponse {
        let now = Date()
        func entry(_ id: Int64, _ role: String, _ text: String) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": [["type": "text", "text": text]]]
        }
        return AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": [
                entry(2, "assistant", "The quota endpoint is in place at `GET /api/v2/workspaces/quota`. It returns the "
                    + "credits each member has used and their budget, and the tests cover an empty organization."),
                entry(1, "user", "Add an endpoint that reports each member's workspace quota."),
            ],
            "queued_messages": queued ? [[
                "id": 9, "chat_id": chatID, "busy_behavior": "queue", "created_at": AgentsHarness.stamp(now),
                "content": [["type": "text", "text": "Also document the endpoint"]],
            ]] : [],
            "has_more": false,
        ])
    }

    private static func conversation(cache: QueryCache, extra: [String: Any], queued: Bool = false) -> ConversationModel {
        let chat = chat(extra: extra)
        let page = page(chatID: chat.id, queued: queued)
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: cache, registry: ChatStoreRegistry())
    }

    /// The chat record or the newest page fails; Try again fails the same way.
    private static func failing(cache: QueryCache, chat chatError: APIError? = nil, messages messagesError: APIError? = nil) -> ConversationModel {
        let chat = chat(extra: [:])
        let page = page(chatID: chat.id, queued: false)
        let service = ConversationService(
            getChat: {
                if let chatError { throw chatError }
                return chat
            },
            fetchMessages: { _, _, _ in
                if let messagesError { throw messagesError }
                return page
            },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: cache, registry: ChatStoreRegistry())
    }
}
#endif
