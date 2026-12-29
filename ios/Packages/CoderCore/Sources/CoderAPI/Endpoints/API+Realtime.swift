import Foundation

// WebSocket routes (docs/05). The builders only name the handshake request;
// `APIClient.webSocketRequest(_:)` adds auth and switches the scheme.

extension API {
    /// `watchChats` (`api.ts:88-98`), `GET /api/v2/chats/watch`. No query
    /// parameters: the token goes in a header (docs/05 section 8 note 3).
    public static func watchChats() -> APIRequest<EmptyResponse> {
        APIRequest(method: .get, path: "/api/v2/chats/watch", decoding: .empty)
    }

    /// `watchChat` (`api.ts:71-84`), `GET /api/v2/chats/{chatID}/stream`.
    ///
    /// The web always sends `snapshot_version`, the store's synced snapshot
    /// version (`api.ts:75-76`, docs/05 section 2.1). It adds
    /// `coder_session_token` to the query only when a header token is set
    /// (`api.ts:77-80`); here the token always goes in a header, so the
    /// builder never adds it.
    public static func streamChat(chatID: String, snapshotVersion: Int64) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .get,
            path: "/api/v2/chats/\(encodeURIComponent(chatID))/stream",
            query: [URLQueryItem(name: "snapshot_version", value: String(snapshotVersion))],
            decoding: .empty
        )
    }
}
