import Foundation
import CoderModels

// Chat endpoints. docs/04 section 2. Builders mirror `API.experimental` in
// `site/src/api/api.ts` and keep its parameter order, because
// `getURLWithSearchParams` serializes in object insertion order.

extension API {
    /// `getChats` (`api.ts:3295-3310`), `GET /api/v2/chats`.
    ///
    /// Callers pass what the web passes: the sidebar sends `limit`, `offset`,
    /// `q` and `project_id` (`queries/chats.ts:1343-1352`); search sends
    /// `limit` and `q` (`queries/chats.ts:1428-1436`).
    public static func getChats(
        afterID: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil,
        q: String? = nil,
        projectID: String? = nil
    ) -> APIRequest<[Chat]> {
        var params = SearchParams()
        params.add("after_id", afterID)
        params.add("limit", limit)
        params.add("offset", offset)
        params.add("q", q)
        params.add("project_id", projectID)
        return APIRequest(method: .get, path: "/api/v2/chats", query: params.items)
    }

    /// `getChat` (`api.ts:3458-3468`), `GET /api/v2/chats/{chatID}`.
    public static func getChat(chatID: String) -> APIRequest<Chat> {
        APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))")
    }

    /// `getChatMessages` (`api.ts:3478-3501`), `GET /api/v2/chats/{chatID}/messages`.
    ///
    /// The web adds a parameter only when it is truthy (`if (opts?.before_id)`),
    /// so a value of 0 is omitted, and the order is before_id, after_id, limit.
    public static func getChatMessages(
        chatID: String,
        beforeID: Int64? = nil,
        afterID: Int64? = nil,
        limit: Int? = nil
    ) -> APIRequest<ChatMessagesResponse> {
        var params = SearchParams()
        if let beforeID, beforeID != 0 {
            params.add("before_id", String(beforeID))
        }
        if let afterID, afterID != 0 {
            params.add("after_id", String(afterID))
        }
        if let limit, limit != 0 {
            params.add("limit", limit)
        }
        return APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/messages", query: params.items)
    }

    /// `getChatAttachments` (`api.ts:3514-3532`), `GET /api/v2/chats/{chat}/attachments`:
    /// the file parts of messages before `before_id`, newest first.
    public static func getChatAttachments(chatID: String, beforeID: Int64? = nil) -> APIRequest<ChatAttachmentsResponse> {
        var params = SearchParams()
        if let beforeID { params.add("before_id", String(beforeID)) }
        return APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/attachments", query: params.items)
    }

    /// The calls that `bash` commands of one assistant message made, in pages of 200.
    public static func getChatNestedCalls(chatID: String, messageID: Int64, page: String? = nil) -> APIRequest<ChatNestedCallSnapshot> {
        var params = SearchParams()
        params.add("min_message_id", String(messageID))
        params.add("before_message_id", String(messageID + 1))
        params.add("limit", 200)
        if let page { params.add("page", page) }
        return APIRequest(method: .get, path: "/api/v2/chats/fork/\(encodeURIComponent(chatID))/nested-calls", query: params.items)
    }

    /// A WebSocket with the changes of the chat's calls after a cursor.
    public static func watchChatNestedCalls(chatID: String, after cursor: Int64) -> APIRequest<EmptyResponse> {
        var params = SearchParams()
        params.add("after", String(cursor))
        return APIRequest(method: .get, path: "/api/v2/chats/fork/\(encodeURIComponent(chatID))/nested-calls/watch", query: params.items, decoding: .empty)
    }

    /// The workspace that the agent waits for. The body is empty when it does not wait.
    public static func getChatWorkspaceRequest(chatID: String) -> APIRequest<Data> {
        APIRequest(method: .get, path: "/api/v2/chats/fork/\(encodeURIComponent(chatID))/workspace-request", decoding: .data)
    }

    public static func answerChatWorkspaceRequest(chatID: String, request: AnswerChatWorkspaceRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.post, "/api/v2/chats/fork/\(encodeURIComponent(chatID))/workspace-request/answer", body: request, decoding: .empty)
    }

    /// `getChatProjects` (`api.ts:3311-3316`), `GET /api/experimental/chats/projects`.
    public static func getChatProjects() -> APIRequest<[ChatProject]> {
        APIRequest(method: .get, path: "/api/experimental/chats/projects")
    }

    /// `getChatModels` (`api.ts:4188-4204`), `GET /api/v2/organizations/{organizationID}/chats/models`.
    /// The id goes through `encodeURIComponent` on the web.
    public static func getChatModels(organizationID: String) -> APIRequest<OrganizationChatModelsResponse> {
        APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organizationID))/chats/models")
    }

    /// `getChatModel` (`api.ts:4201-4209`, `chatModelPath` `api.ts:355-356`),
    /// `GET /api/v2/organizations/{organizationID}/chats/models/{modelID}`.
    public static func getChatModel(organizationID: String, modelID: String) -> APIRequest<ChatModel> {
        APIRequest(
            method: .get,
            path: "/api/v2/organizations/\(encodeURIComponent(organizationID))/chats/models/\(encodeURIComponent(modelID))"
        )
    }
}

/// Mirrors `encodeURIComponent` (`ECMA-262`): leaves A-Z a-z 0-9
/// `- _ . ! ~ * ' ( )` and percent-encodes everything else as UTF-8 bytes.
/// Distinct from `FormURLEncoding.encodeComponent`, which is the stricter
/// form-urlencoded encoding for query strings only. Internal so
/// API+ChatComposer.swift can reuse it for Content-Disposition.
func encodeURIComponent(_ string: String) -> String {
    var result = ""
    for byte in string.utf8 {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"),
             UInt8(ascii: "."), UInt8(ascii: "!"), UInt8(ascii: "~"), UInt8(ascii: "*"),
             UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"):
            result.unicodeScalars.append(Unicode.Scalar(byte))
        default:
            result += String(format: "%%%02X", byte)
        }
    }
    return result
}
