import Foundation
import CoderModels

// Right panel endpoints: git watch, diff contents, chat cost and app
// previews. Builders mirror `API` in `site/src/api/api.ts` and keep their
// parameter order.

extension API {
    /// `getChatDiffContents` (`api.ts:3641-3654`), `GET /api/v2/chats/{chatID}/diff`.
    ///
    /// With a `ref` the web passes both parameters unconditionally, even when
    /// empty (`api.ts:3646-3649`), so `SearchParams` cannot be used here
    /// because it drops empty values.
    public static func getChatDiffContents(chatID: String, ref: DiffStatusRef?) -> APIRequest<ChatDiffContents> {
        var query: [URLQueryItem] = []
        if let ref {
            query = [
                URLQueryItem(name: "origin", value: ref.remoteOrigin),
                URLQueryItem(name: "branch", value: ref.gitBranch),
            ]
        }
        return APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/diff", query: query)
    }

    public static func getChatDiffLocalFile(chatID: String, repoRoot: String, path: String) -> APIRequest<ChatDiffFileContents> {
        APIRequest(
            method: .get,
            path: "/api/v2/chats/\(encodeURIComponent(chatID))/diff/local-file",
            query: [URLQueryItem(name: "repo_root", value: repoRoot), URLQueryItem(name: "path", value: path)]
        )
    }

    /// Without parameters the route answers 400, and a server without it 404 (DECISIONS P71).
    public static func probeChatDiffLocalFile(chatID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/diff/local-file", decoding: .empty)
    }

    /// `getChatCost` (`api.ts:3468-3477`), `GET /api/v2/chats/{chatID}/cost`.
    public static func getChatCost(chatID: String) -> APIRequest<ChatCost> {
        APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/cost")
    }

    /// `watchChatGit` (`api.ts:100-102`), `GET /api/v2/chats/{chatID}/stream/git`.
    /// No query parameters: the token goes in a header, as for `watchChats`.
    public static func watchChatGit(chatID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/stream/git", decoding: .empty)
    }

    /// `getPreviewAddress`, `POST /api/experimental/workspaces/{workspaceID}/app-previews/address`:
    /// where a preview loads, without signing in. It mints no key.
    public static func getPreviewAddress(
        workspaceID: String, request: AppPreviewSignInRequest
    ) -> APIRequest<AppPreviewSignInResponse> {
        APIRequest.json(.post, "/api/experimental/workspaces/\(encodeURIComponent(workspaceID))/app-previews/address", body: request)
    }

    /// `signInToPreview`, `POST /api/experimental/workspaces/{workspaceID}/app-previews/sign-in`:
    /// a preview URL carrying a short-lived sign-in token for its host.
    public static func signInToPreview(
        workspaceID: String, request: AppPreviewSignInRequest
    ) -> APIRequest<AppPreviewSignInResponse> {
        APIRequest.json(.post, "/api/experimental/workspaces/\(encodeURIComponent(workspaceID))/app-previews/sign-in", body: request)
    }

    /// `watchAppPreview`, WebSocket `GET /api/experimental/workspaces/{workspaceID}/app-previews/watch`.
    /// Each frame is one `AppPreviewWatchEvent`.
    public static func watchAppPreview(workspaceID: String, agentName: String, previewSlug: String) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .get,
            path: "/api/experimental/workspaces/\(encodeURIComponent(workspaceID))/app-previews/watch",
            query: [URLQueryItem(name: "agent_name", value: agentName), URLQueryItem(name: "preview_slug", value: previewSlug)],
            decoding: .empty
        )
    }
}
