import Foundation
import CoderModels

// Chat action and sharing endpoints. Builders mirror the ACL and title
// methods of `API.experimental` in `site/src/api/api.ts` and keep their
// parameter order.

extension API {
    /// `proposeChatTitle` (`api.ts:3548-3553`), `POST /api/v2/chats/{chatID}/title/propose`.
    public static func proposeChatTitle(chatID: String) -> APIRequest<ProposeChatTitleResponse> {
        APIRequest(method: .post, path: "/api/v2/chats/\(encodeURIComponent(chatID))/title/propose")
    }

    /// `getChatACL` (`api.ts:3281-3286`), `GET /api/v2/chats/{chatID}/acl`.
    public static func getChatACL(chatID: String) -> APIRequest<ChatACL> {
        APIRequest(method: .get, path: "/api/v2/chats/\(encodeURIComponent(chatID))/acl")
    }

    /// `updateChatACL` (`api.ts:3288-3293`), `PATCH /api/v2/chats/{chatID}/acl`.
    /// The web ignores the response body.
    public static func updateChatACL(chatID: String, request: UpdateChatACL) -> APIRequest<EmptyResponse> {
        APIRequest.json(.patch, "/api/v2/chats/\(encodeURIComponent(chatID))/acl", body: request, decoding: .empty)
    }

    /// `getOrganizationPaginatedMembers` (`api.ts:713-725`),
    /// `GET /api/v2/organizations/{organization}/paginated-members`.
    ///
    /// The web passes `{ limit: 0 }` to fetch every member; the order is
    /// limit, offset, q, matching `getURLWithSearchParams` insertion order.
    /// `SearchParams.add` keeps `0` (only nil and "" are dropped).
    public static func getOrganizationPaginatedMembers(
        organization: String,
        limit: Int? = nil,
        offset: Int? = nil,
        q: String? = nil
    ) -> APIRequest<PaginatedMembersResponse> {
        var params = SearchParams()
        params.add("limit", limit)
        params.add("offset", offset)
        params.add("q", q)
        return APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organization))/paginated-members", query: params.items)
    }

    /// `getGroupsByOrganization` (`api.ts:2233-2240`),
    /// `GET /api/v2/organizations/{organization}/groups`.
    public static func getGroupsByOrganization(organization: String) -> APIRequest<[Group]> {
        APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organization))/groups")
    }
}