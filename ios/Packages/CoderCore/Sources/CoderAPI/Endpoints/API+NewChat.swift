import Foundation
import CoderModels

// New chat endpoints. Builders mirror `API.experimental` in
// `site/src/api/api.ts` and keep its parameter order.

extension API {
    /// `createChat` (`api.ts:3534-3539`), `POST /api/v2/chats`.
    public static func createChat(request: CreateChatRequest) -> APIRequest<Chat> {
        APIRequest.json(.post, "/api/v2/chats", body: request)
    }

    /// `getWorkspaces` (`api.ts:1309-1315`), `GET /api/v2/workspaces`.
    /// Keep `limit` unguarded: the web sends `limit=0` for all workspaces and
    /// `getURLWithSearchParams` keeps a 0 value.
    public static func getWorkspaces(q: String? = nil, limit: Int? = nil) -> APIRequest<WorkspacesResponse> {
        var params = SearchParams()
        params.add("q", q)
        params.add("limit", limit)
        return APIRequest(method: .get, path: "/api/v2/workspaces", query: params.items)
    }

    /// `getMCPServerConfigs` (`api.ts:4272-4279`), `GET /api/v2/organizations/{organizationID}/mcp-servers`.
    public static func getMCPServerConfigs(organizationID: String) -> APIRequest<[MCPServerConfig]> {
        APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organizationID))/mcp-servers")
    }

    /// `getUserChatPersonalModelOverrides` (`api.ts:3863-3871`), `GET /api/v2/organizations/{organizationID}/members/{user}/chats/model-overrides`.
    public static func getUserChatPersonalModelOverrides(
        organizationID: String,
        user: String = "me"
    ) -> APIRequest<UserChatPersonalModelOverridesResponse> {
        APIRequest(
            method: .get,
            path: "/api/v2/organizations/\(encodeURIComponent(organizationID))/members/\(encodeURIComponent(user))/chats/model-overrides"
        )
    }

    /// `getAIProviders` (`api.ts:3145-3150`), `GET /api/v2/ai/providers`.
    public static func getAIProviders() -> APIRequest<[AIProvider]> {
        APIRequest(method: .get, path: "/api/v2/ai/providers")
    }
}
