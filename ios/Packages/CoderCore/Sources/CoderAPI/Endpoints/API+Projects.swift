import Foundation
import CoderModels

// Chat project endpoints. docs/04 section 11. Builders mirror `API.experimental`
// in `site/src/api/api.ts`. The organization and project segments are not
// encoded on the web (`api.ts:376-383`); only skill names are.

extension API {
    /// `getChatProjectSummaries` (`api.ts:3413-3420`),
    /// `GET /api/experimental/chats/projects/summaries`: the caller's own
    /// activity and pin per project.
    public static func getChatProjectSummaries() -> APIRequest<[ChatProjectSummary]> {
        APIRequest(method: .get, path: "/api/experimental/chats/projects/summaries")
    }

    /// `pinChatProject` (`api.ts:3422-3429`),
    /// `PUT .../chats/projects/{projectID}/pin`. The pin is the caller's.
    public static func pinChatProject(organizationID: String, projectID: String) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .put,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/pin",
            decoding: .empty
        )
    }

    /// `unpinChatProject` (`api.ts:3437-3444`),
    /// `DELETE .../chats/projects/{projectID}/pin`.
    public static func unpinChatProject(organizationID: String, projectID: String) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .delete,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/pin",
            decoding: .empty
        )
    }

    /// `reorderChatProjectPins` (`api.ts:3431-3435`),
    /// `PUT /api/experimental/chats/projects/pins/order`.
    public static func reorderChatProjectPins(_ request: ReorderChatProjectPinsRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.put, "/api/experimental/chats/projects/pins/order", body: request, decoding: .empty)
    }

    /// `createChatProject` (`api.ts:3318-3327`),
    /// `POST /api/experimental/organizations/{organizationID}/chats/projects`.
    public static func createChatProject(
        organizationID: String,
        request: CreateChatProjectRequest
    ) -> APIRequest<ChatProject> {
        APIRequest.json(.post, "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects", body: request)
    }

    /// `updateChatProject` (`api.ts:3329-3339`),
    /// `PATCH /api/experimental/organizations/{organizationID}/chats/projects/{projectID}`.
    public static func updateChatProject(
        organizationID: String,
        projectID: String,
        request: UpdateChatProjectRequest
    ) -> APIRequest<ChatProject> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))",
            body: request
        )
    }

    /// `deleteChatProject` (`api.ts:3341-3348`), 204.
    public static func deleteChatProject(organizationID: String, projectID: String) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .delete,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))",
            decoding: .empty
        )
    }

    /// `getChatProjectSkills` (`api.ts:3350-3358`),
    /// `GET .../chats/projects/{projectID}/skills`.
    public static func getChatProjectSkills(
        organizationID: String,
        projectID: String
    ) -> APIRequest<[SkillMetadata]> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/skills"
        )
    }

    /// `getChatProjectSkill` (`api.ts:3360-3369`),
    /// `GET .../chats/projects/{projectID}/skills/{name}`. The name goes
    /// through `encodeURIComponent` on the web (`api.ts:378-383`).
    public static func getChatProjectSkill(
        organizationID: String,
        projectID: String,
        name: String
    ) -> APIRequest<Skill> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/skills/\(encodeURIComponent(name))"
        )
    }

    /// `createChatProjectSkill` (`api.ts:3371-3381`),
    /// `POST .../chats/projects/{projectID}/skills`. 201.
    public static func createChatProjectSkill(
        organizationID: String,
        projectID: String,
        request: CreateSkillRequest
    ) -> APIRequest<Skill> {
        APIRequest.json(
            .post,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/skills",
            body: request
        )
    }

    /// `updateChatProjectSkill` (`api.ts:3383-3394`),
    /// `PATCH .../chats/projects/{projectID}/skills/{name}`. The name goes
    /// through `encodeURIComponent` on the web (`api.ts:378-383`).
    public static func updateChatProjectSkill(
        organizationID: String,
        projectID: String,
        name: String,
        request: UpdateSkillRequest
    ) -> APIRequest<Skill> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/skills/\(encodeURIComponent(name))",
            body: request
        )
    }

    /// `deleteChatProjectSkill` (`api.ts:3396-3404`),
    /// `DELETE .../chats/projects/{projectID}/skills/{name}`. 204.
    public static func deleteChatProjectSkill(
        organizationID: String,
        projectID: String,
        name: String
    ) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .delete,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/skills/\(encodeURIComponent(name))",
            decoding: .empty
        )
    }

    /// `getChatProjectInstructions` (`api.ts:3406-3414`),
    /// `GET .../chats/projects/{projectID}/instructions`.
    public static func getChatProjectInstructions(
        organizationID: String,
        projectID: String
    ) -> APIRequest<ChatProjectInstructions> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/instructions"
        )
    }

    /// `updateChatProjectInstructions` (`api.ts:3416-3426`),
    /// `PUT .../chats/projects/{projectID}/instructions`.
    public static func updateChatProjectInstructions(
        organizationID: String,
        projectID: String,
        request: UpdateChatProjectInstructionsRequest
    ) -> APIRequest<ChatProjectInstructions> {
        APIRequest.json(
            .put,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/instructions",
            body: request
        )
    }

    /// `deleteChatProjectInstructions` (`api.ts:3428-3435`),
    /// `DELETE .../chats/projects/{projectID}/instructions`. 204.
    public static func deleteChatProjectInstructions(
        organizationID: String,
        projectID: String
    ) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .delete,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/instructions",
            decoding: .empty
        )
    }

    /// `getChatProjectACL` (`api.ts:3437-3445`),
    /// `GET .../chats/projects/{projectID}/acl`.
    public static func getChatProjectACL(
        organizationID: String,
        projectID: String
    ) -> APIRequest<ChatProjectACL> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/acl"
        )
    }

    /// `updateChatProjectACL` (`api.ts:3447-3456`),
    /// `PATCH .../chats/projects/{projectID}/acl`. 204.
    public static func updateChatProjectACL(
        organizationID: String,
        projectID: String,
        request: UpdateChatProjectACL
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/projects/\(encodeURIComponent(projectID))/acl",
            body: request,
            decoding: .empty
        )
    }
}