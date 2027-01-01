import Foundation
import CoderModels

// Composer endpoints. Builders mirror the chat send, edit, queue, upload and
// prompt methods of `API.experimental` in `site/src/api/api.ts` and keep their
// parameter order.

extension API {
    /// `createChatMessage` (`api.ts:3555-3563`), `POST /api/v2/chats/{chatID}/messages`.
    /// The web ignores the reply. This app reads its IDs from the raw body,
    /// so a body it cannot decode never fails a send the server accepted.
    public static func createChatMessage(
        chatID: String,
        request: CreateChatMessageRequest
    ) -> APIRequest<Data> {
        APIRequest.json(.post, "/api/v2/chats/\(encodeURIComponent(chatID))/messages", body: request, decoding: .data)
    }

    /// `editChatMessage` (`api.ts:3566-3574`), `PATCH /api/v2/chats/{chatID}/messages/{messageID}`.
    /// The web ignores the reply.
    public static func editChatMessage(
        chatID: String,
        messageID: Int64,
        request: EditChatMessageRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(.patch, "/api/v2/chats/\(encodeURIComponent(chatID))/messages/\(messageID)", body: request, decoding: .empty)
    }

    /// `interruptChat` (`api.ts:3577-3582`), `POST /api/v2/chats/{chatID}/interrupt`.
    public static func interruptChat(chatID: String) -> APIRequest<Chat> {
        APIRequest(method: .post, path: "/api/v2/chats/\(encodeURIComponent(chatID))/interrupt")
    }

    /// `compactChat` (`api.ts:3589-3594`), `POST /api/v2/chats/{chatID}/compact`.
    public static func compactChat(chatID: String) -> APIRequest<Chat> {
        APIRequest(method: .post, path: "/api/v2/chats/\(encodeURIComponent(chatID))/compact")
    }

    /// `clearChat` (`api.ts:3596-3601`), `POST /api/v2/chats/{chatID}/clear`.
    public static func clearChat(chatID: String) -> APIRequest<Chat> {
        APIRequest(method: .post, path: "/api/v2/chats/\(encodeURIComponent(chatID))/clear")
    }

    /// `refreshChatContext` (`api.ts:3607-3612`), `PUT /api/v2/chats/{chatID}/context`:
    /// re-pins the workspace context and clears the dirty marker.
    public static func refreshChatContext(chatID: String) -> APIRequest<Chat> {
        APIRequest(method: .put, path: "/api/v2/chats/\(encodeURIComponent(chatID))/context")
    }

    /// `deleteChatQueuedMessage` (`api.ts:3614-3618`), `DELETE /api/v2/chats/{chatID}/queue/{queuedMessageID}`.
    public static func deleteChatQueuedMessage(
        chatID: String,
        queuedMessageID: Int64
    ) -> APIRequest<EmptyResponse> {
        APIRequest(method: .delete, path: "/api/v2/chats/\(encodeURIComponent(chatID))/queue/\(queuedMessageID)", decoding: .empty)
    }

    /// `promoteChatQueuedMessage` (`api.ts:3621-3627`), `POST /api/v2/chats/{chatID}/queue/{queuedMessageID}/promote`.
    /// The web ignores the 202 response body.
    public static func promoteChatQueuedMessage(
        chatID: String,
        queuedMessageID: Int64
    ) -> APIRequest<EmptyResponse> {
        APIRequest(method: .post, path: "/api/v2/chats/\(encodeURIComponent(chatID))/queue/\(queuedMessageID)/promote", decoding: .empty)
    }

    /// `editChatQueuedMessage` (`api.ts:3630-3639`), `PATCH /api/v2/chats/{chatID}/queue/{queuedMessageID}`.
    public static func editChatQueuedMessage(
        chatID: String,
        queuedMessageID: Int64,
        request: EditChatQueuedMessageRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(.patch, "/api/v2/chats/\(encodeURIComponent(chatID))/queue/\(queuedMessageID)", body: request, decoding: .empty)
    }

    /// `updateChat` (`api.ts:3541-3546`), `PATCH /api/v2/chats/{chatID}`.
    public static func updateChat(
        chatID: String,
        request: UpdateChatRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(.patch, "/api/v2/chats/\(encodeURIComponent(chatID))", body: request, decoding: .empty)
    }

    /// `getChatPrompts` (`api.ts:3505-3512`), `GET /api/v2/chats/{chatID}/prompts`.
    public static func getChatPrompts(chatID: String, limit: Int? = nil) -> APIRequest<ChatPromptsResponse> {
        var params = SearchParams()
        params.add("limit", limit)
        return APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/prompts", query: params.items)
    }

    /// `uploadChatFile` (`api.ts:3259-3271`), `POST /api/v2/chats/files?organization={organizationID}`.
    /// The raw bytes are the body; the filename travels in Content-Disposition
    /// (`chatFileUploadHeaders`, `api.ts:404-407`).
    public static func uploadChatFile(
        organizationID: String,
        fileName: String,
        contentType: String,
        data: Data
    ) -> APIRequest<UploadChatFileResponse> {
        APIRequest(
            method: .post,
            path: "/api/v2/chats/files",
            query: [URLQueryItem(name: "organization", value: organizationID)],
            body: data,
            contentType: contentType.isEmpty ? "application/octet-stream" : contentType,
            headers: chatFileUploadHeaders(fileName)
        )
    }

    /// `uploadChatWorkspaceFile` (`api.ts:3243-3256`), `POST /api/v2/chats/{chatID}/workspace-files`.
    /// Same raw-body upload as `uploadChatFile`.
    /// The server answers only once the workspace has the whole file, which
    /// for a large one takes longer than the default wait.
    public static func uploadChatWorkspaceFile(
        chatID: String,
        fileName: String,
        contentType: String,
        data: Data
    ) -> APIRequest<UploadChatWorkspaceFileResponse> {
        APIRequest(
            method: .post,
            path: "/api/v2/chats/\(encodeURIComponent(chatID))/workspace-files",
            body: data,
            contentType: contentType.isEmpty ? "application/octet-stream" : contentType,
            headers: chatFileUploadHeaders(fileName),
            idleTimeout: 300
        )
    }

    /// `getChatFileText` (`api.ts:3273-3277`), `GET /api/v2/chats/files/{fileID}`.
    /// The web reads the body as text; the app keeps the raw bytes.
    public static func getChatFile(fileID: String) -> APIRequest<Data> {
        APIRequest(method: .get, path: "/api/v2/chats/files/\(encodeURIComponent(fileID))", decoding: .data, responseLimit: ResponseLimit.chatFile)
    }
}

/// `chatFileUploadHeaders` (`api.ts:404-407`): the filename goes in
/// Content-Disposition with RFC 5987 encoding, because placing a raw
/// non-ASCII name directly in a header is not allowed.
private func chatFileUploadHeaders(_ fileName: String) -> [String: String] {
    [
        "Content-Disposition": "attachment; filename=\"file\"; filename*=UTF-8''\(encodeURIComponent(fileName))",
    ]
}