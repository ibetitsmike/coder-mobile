import Foundation
import CoderModels

// Workspace endpoints. Builders mirror the workspace methods of
// `API.experimental` in `site/src/api/api.ts` and keep their parameter order.

extension API {
    /// `getWorkspace` (`api.ts:1297-1306`), `GET /api/v2/workspaces/{workspaceID}`.
    /// The caller passes no `WorkspaceOptions` params.
    public static func getWorkspace(workspaceID: String) -> APIRequest<Workspace> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))")
    }

    /// `watchWorkspace` (`api.ts:63-69`), WebSocket `GET /api/v2/workspaces/{workspaceID}/watch-ws`.
    /// Frames are `ServerSentEvent` JSON; the token goes in a header.
    public static func watchWorkspace(workspaceID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/watch-ws", decoding: .empty)
    }

    /// `getWorkspaceBuilds` (`api.ts:1866-1875`), `GET /api/v2/workspaces/{workspaceID}/builds`.
    /// The caller passes no `WorkspaceBuildsRequest` params.
    public static func getWorkspaceBuilds(workspaceID: String) -> APIRequest<[WorkspaceBuild]> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/builds")
    }

    /// `getWorkspaceBuilds` with `{limit, offset}`, a page of
    /// `infiniteWorkspaceBuilds` (`queries/workspaceBuilds.ts:64-89`).
    public static func getWorkspaceBuilds(workspaceID: String, limit: Int, offset: Int) -> APIRequest<[WorkspaceBuild]> {
        var params = SearchParams()
        params.add("limit", limit)
        params.add("offset", offset)
        return APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/builds", query: params.items)
    }

    /// `postWorkspaceBuild` (`api.ts:1391-1400`), `POST /api/v2/workspaces/{workspaceID}/builds`.
    public static func postWorkspaceBuild(
        workspaceID: String,
        request: CreateWorkspaceBuildRequest
    ) -> APIRequest<WorkspaceBuild> {
        APIRequest.json(.post, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/builds", body: request)
    }

    /// `deleteWorkspace` (`api.ts:1436-1441`): a build with transition `delete`.
    public static func deleteWorkspace(workspaceID: String) -> APIRequest<WorkspaceBuild> {
        postWorkspaceBuild(workspaceID: workspaceID, request: CreateWorkspaceBuildRequest(transition: .delete))
    }
}

// Workspace screens (docs/08, M7).
extension API {
    /// `getWorkspaces` (`api.ts:1309-1315`), `GET /api/v2/workspaces`. The web
    /// passes `{limit, offset, q}` in that order (`WorkspacesPage.tsx:106-110`)
    /// through `getURLWithSearchParams`, which keeps `offset=0`.
    public static func getWorkspaces(q: String, limit: Int, offset: Int) -> APIRequest<WorkspacesResponse> {
        var params = SearchParams()
        params.add("limit", limit)
        params.add("offset", offset)
        params.add("q", q)
        return APIRequest(method: .get, path: "/api/v2/workspaces", query: params.items)
    }

    /// `getWorkspaceQuota` (`api.ts:2451-2460`),
    /// `GET /api/v2/organizations/{organizationName}/members/{username}/workspace-quota`.
    public static func getWorkspaceQuota(organizationName: String, username: String) -> APIRequest<WorkspaceQuota> {
        APIRequest(
            method: .get,
            path: "/api/v2/organizations/\(encodeURIComponent(organizationName))/members/\(encodeURIComponent(username))/workspace-quota"
        )
    }

    /// `getWorkspaceByOwnerAndName` (`api.ts:1317-1328`) with the
    /// `include_deleted: true` the workspace page passes (`queries/workspaces.ts:57-65`).
    public static func getWorkspaceByOwnerAndName(username: String, workspaceName: String) -> APIRequest<Workspace> {
        APIRequest(
            method: .get,
            path: "/api/v2/users/\(encodeURIComponent(username))/workspace/\(encodeURIComponent(workspaceName))",
            query: [URLQueryItem(name: "include_deleted", value: "true")]
        )
    }

    /// `getWorkspaceBuildByNumber` (`api.ts:1330-1340`), polled by `waitForBuild`.
    public static func getWorkspaceBuildByNumber(
        username: String,
        workspaceName: String,
        buildNumber: Int
    ) -> APIRequest<WorkspaceBuild> {
        APIRequest(method: .get, path: "/api/v2/users/\(encodeURIComponent(username))/workspace/\(encodeURIComponent(workspaceName))/builds/\(buildNumber)")
    }

    /// `startWorkspace` (`api.ts:1411-1424`).
    public static func startWorkspace(
        workspaceID: String,
        templateVersionID: String,
        logLevel: ProvisionerLogLevel? = nil,
        buildParameters: [WorkspaceBuildParameter]? = nil
    ) -> APIRequest<WorkspaceBuild> {
        var request = CreateWorkspaceBuildRequest(transition: .start)
        request.templateVersionID = templateVersionID
        request.logLevel = logLevel
        request.richParameterValues = buildParameters
        request.reason = .dashboard
        return postWorkspaceBuild(workspaceID: workspaceID, request: request)
    }

    /// `stopWorkspace` (`api.ts:1426-1434`). No `reason` is sent.
    public static func stopWorkspace(workspaceID: String, logLevel: ProvisionerLogLevel? = nil) -> APIRequest<WorkspaceBuild> {
        var request = CreateWorkspaceBuildRequest(transition: .stop)
        request.logLevel = logLevel
        return postWorkspaceBuild(workspaceID: workspaceID, request: request)
    }

    /// `deleteWorkspace` with `DeleteWorkspaceOptions` (`api.ts:1436-1441`, `322-325`).
    public static func deleteWorkspace(
        workspaceID: String,
        orphan: Bool?,
        logLevel: ProvisionerLogLevel? = nil
    ) -> APIRequest<WorkspaceBuild> {
        var request = CreateWorkspaceBuildRequest(transition: .delete)
        request.orphan = orphan
        request.logLevel = logLevel
        return postWorkspaceBuild(workspaceID: workspaceID, request: request)
    }

    /// The `changeWorkspaceVersion` start build (`api.ts:2754-2766`): no `reason`.
    public static func changeWorkspaceVersionBuild(
        workspaceID: String,
        templateVersionID: String,
        buildParameters: [WorkspaceBuildParameter] = []
    ) -> APIRequest<WorkspaceBuild> {
        var request = CreateWorkspaceBuildRequest(transition: .start)
        request.templateVersionID = templateVersionID
        request.richParameterValues = buildParameters
        return postWorkspaceBuild(workspaceID: workspaceID, request: request)
    }

    /// `cancelWorkspaceBuild` (`api.ts:1443-1454`): `PATCH` with a null body;
    /// `expect_status` only for `pending` or `running` (`queries/workspaces.ts:424-433`).
    public static func cancelWorkspaceBuild(buildID: String, expectStatus: String?) -> APIRequest<EmptyResponse> {
        var params = SearchParams()
        params.add("expect_status", expectStatus)
        return APIRequest(method: .patch, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/cancel", query: params.items, decoding: .empty)
    }

    /// `updateWorkspaceDormancy` (`api.ts:1456-1467`), returns the workspace.
    public static func updateWorkspaceDormancy(workspaceID: String, dormant: Bool) -> APIRequest<Workspace> {
        APIRequest.json(.put, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/dormant", body: UpdateWorkspaceDormancy(dormant: dormant))
    }

    /// `putFavoriteWorkspace` (`api.ts:2895-2897`), no body.
    public static func putFavoriteWorkspace(workspaceID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .put, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/favorite", decoding: .empty)
    }

    /// `deleteFavoriteWorkspace` (`api.ts:2899-2901`).
    public static func deleteFavoriteWorkspace(workspaceID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .delete, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/favorite", decoding: .empty)
    }

    /// `putWorkspaceExtension` (`api.ts:1897-1904`): `{"deadline": ISO 8601}`.
    public static func putWorkspaceExtension(workspaceID: String, deadline: Date) -> APIRequest<EmptyResponse> {
        APIRequest.json(
            .put,
            "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/extend",
            body: PutExtendWorkspaceRequest(deadline: Timestamp(date: deadline)),
            decoding: .empty
        )
    }

    /// `putWorkspaceAutostart`.
    public static func putWorkspaceAutostart(workspaceID: String, schedule: String) -> APIRequest<EmptyResponse> {
        APIRequest.json(.put, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/autostart", body: UpdateWorkspaceAutostartRequest(schedule: schedule), decoding: .empty)
    }

    /// `putWorkspaceAutostop`.
    public static func putWorkspaceAutostop(workspaceID: String, ttlMs: Int64?) -> APIRequest<EmptyResponse> {
        APIRequest.json(.put, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/ttl", body: UpdateWorkspaceTTLRequest(ttlMs: ttlMs), decoding: .empty)
    }

    /// `getTemplate` (`api.ts:971-977`).
    public static func getTemplate(templateID: String) -> APIRequest<Template> {
        APIRequest(method: .get, path: "/api/v2/templates/\(encodeURIComponent(templateID))")
    }

    /// `getTemplates()` without options (`api.ts:979-990`), as the list page
    /// calls it for the template filter (`WorkspacesPage.tsx:75`).
    public static func getTemplates() -> APIRequest<[Template]> {
        APIRequest(method: .get, path: "/api/v2/templates")
    }

    /// `getTemplateVersion` (`api.ts:1021-1028`).
    public static func getTemplateVersion(versionID: String) -> APIRequest<TemplateVersion> {
        APIRequest(method: .get, path: "/api/v2/templateversions/\(encodeURIComponent(versionID))")
    }

    /// `getTemplateVersionPresets` (`api.ts:1402-1409`), null for a version
    /// without presets.
    public static func getTemplateVersionPresets(versionID: String) -> APIRequest<[TemplateVersionPreset]?> {
        APIRequest(method: .get, path: "/api/v2/templateversions/\(encodeURIComponent(versionID))/presets")
    }

    /// `getTemplateVersionExternalAuth` (`api.ts:1115-1124`).
    public static func getTemplateVersionExternalAuth(versionID: String, userID: String) -> APIRequest<[TemplateVersionExternalAuth]> {
        APIRequest(
            method: .get,
            path: "/api/v2/templateversions/\(encodeURIComponent(versionID))/external-auth",
            query: [URLQueryItem(name: "user_id", value: userID)]
        )
    }

    /// `createWorkspace` (`api.ts:1568-1578`).
    public static func createWorkspace(userID: String, request: CreateWorkspaceRequest) -> APIRequest<Workspace> {
        APIRequest.json(.post, "/api/v2/users/\(encodeURIComponent(userID))/workspaces", body: request)
    }

    /// `getDynamicParameters` (`api.ts:2704-2734`) through
    /// `getTemplateVersionDynamicParameters` (`api.ts:1126-1131`): the old
    /// build parameters become `inputs`, a later duplicate name winning.
    public static func evaluateDynamicParameters(
        templateVersionID: String,
        ownerID: String,
        buildParameters: [WorkspaceBuildParameter] = []
    ) -> APIRequest<DynamicParametersResponse> {
        let inputs = Dictionary(buildParameters.map { ($0.name, $0.value) }) { _, later in later }
        return APIRequest.json(
            .post,
            "/api/v2/templateversions/\(encodeURIComponent(templateVersionID))/dynamic-parameters/evaluate",
            body: DynamicParametersRequest(id: 1, inputs: inputs, ownerID: ownerID)
        )
    }

    /// `watchBuildLogsByBuildId` (`api.ts:250-282`): WebSocket with
    /// `follow=true`, then `after` when given. Each frame is one `ProvisionerJobLog`.
    public static func watchBuildLogsByBuildID(buildID: String, after: Int64?) -> APIRequest<EmptyResponse> {
        var query = [URLQueryItem(name: "follow", value: "true")]
        if let after { query.append(URLQueryItem(name: "after", value: String(after))) }
        return APIRequest(method: .get, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/logs", query: query, decoding: .empty)
    }

    /// `getWorkspaceBuild` (`api.ts:1342-1350`).
    public static func getWorkspaceBuild(buildID: String) -> APIRequest<WorkspaceBuild> {
        APIRequest(method: .get, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))")
    }

    /// `reportWorkspaceBuildDebugClick` (`api.ts:1352-1360`).
    public static func reportWorkspaceBuildDebugClick(
        buildID: String,
        request: WorkspaceBuildDebugEventRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(.post, "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/debug-events", body: request, decoding: .empty)
    }

    /// `getWorkspaceBuildParameters` (`api.ts:2671-2678`).
    public static func getWorkspaceBuildParameters(buildID: String) -> APIRequest<[WorkspaceBuildParameter]> {
        APIRequest(method: .get, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/parameters")
    }

    /// `getWorkspaceResolveAutostart` (`api.ts:2799-2806`).
    public static func getWorkspaceResolveAutostart(workspaceID: String) -> APIRequest<ResolveAutostartResponse> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/resolve-autostart")
    }

    /// `getWorkspaceBuildLogs` (`api.ts:1877-1885`), the finished log.
    public static func getWorkspaceBuildLogs(buildID: String) -> APIRequest<[ProvisionerJobLog]> {
        APIRequest(method: .get, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/logs")
    }

    /// `getWorkspaceAgentLogs` (`api.ts:1887-1895`), for `Download logs…`.
    public static func getWorkspaceAgentLogs(agentID: String) -> APIRequest<[WorkspaceAgentLog]> {
        APIRequest(method: .get, path: "/api/v2/workspaceagents/\(encodeURIComponent(agentID))/logs")
    }

    /// `watchWorkspaceAgentLogs` (`api.ts:216-238`): WebSocket with
    /// `follow=true` and `after`. Each frame is a `WorkspaceAgentLog` array.
    public static func watchWorkspaceAgentLogs(agentID: String, after: Int64) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .get,
            path: "/api/v2/workspaceagents/\(encodeURIComponent(agentID))/logs",
            query: [URLQueryItem(name: "follow", value: "true"), URLQueryItem(name: "after", value: String(after))],
            decoding: .empty
        )
    }

    /// `workspaceBuildTimings` (`api.ts:2996-3001`).
    public static func workspaceBuildTimings(buildID: String) -> APIRequest<WorkspaceBuildTimings> {
        APIRequest(method: .get, path: "/api/v2/workspacebuilds/\(encodeURIComponent(buildID))/timings")
    }

    /// `watchAgentMetadata` (`api.ts:52-58`), WebSocket of `ServerSentEvent`
    /// frames whose data is `WorkspaceAgentMetadata[]`.
    public static func watchAgentMetadata(agentID: String) -> APIRequest<EmptyResponse> {
        APIRequest(method: .get, path: "/api/v2/workspaceagents/\(encodeURIComponent(agentID))/watch-metadata-ws", decoding: .empty)
    }

    /// `getAgentListeningPorts` (`api.ts:2462-2469`).
    public static func getAgentListeningPorts(agentID: String) -> APIRequest<WorkspaceAgentListeningPortsResponse> {
        APIRequest(method: .get, path: "/api/v2/workspaceagents/\(encodeURIComponent(agentID))/listening-ports")
    }

    /// `getWorkspaceAgentSharedPorts` (`api.ts:2471-2478`).
    public static func getWorkspaceAgentSharedPorts(workspaceID: String) -> APIRequest<WorkspaceAgentPortShares> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/port-share")
    }

    /// `upsertWorkspaceAgentSharedPort` (`api.ts:2489-2499`), a POST that
    /// answers the one share it saved.
    public static func upsertWorkspaceAgentSharedPort(
        workspaceID: String,
        request: UpsertWorkspaceAgentPortShareRequest
    ) -> APIRequest<WorkspaceAgentPortShare> {
        APIRequest.json(.post, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/port-share", body: request)
    }

    /// `deleteWorkspaceAgentSharedPort` (`api.ts:2501-2511`), a DELETE with a body.
    public static func deleteWorkspaceAgentSharedPort(
        workspaceID: String,
        request: DeleteWorkspaceAgentPortShareRequest
    ) -> APIRequest<EmptyResponse> {
        APIRequest.json(.delete, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/port-share", body: request, decoding: .empty)
    }

    /// `getDeploymentSSHConfig` (`api.ts:2514-2517`).
    public static func getDeploymentSSHConfig() -> APIRequest<SSHConfigResponse> {
        APIRequest(method: .get, path: "/api/v2/deployment/ssh")
    }

    /// `postWorkspaceUsage` (`api.ts:2903-2913`).
    public static func postWorkspaceUsage(workspaceID: String, request: PostWorkspaceUsageRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.post, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/usage", body: request, decoding: .empty)
    }

    /// `terminalWebsocketUrl` (`site/src/utils/terminal.ts:3-54`), WebSocket
    /// `GET /api/v2/workspaceagents/{agentID}/pty`. Parameters keep the web's
    /// order; a proxy's socket adds `signedToken`.
    public static func workspaceAgentPTY(
        agentID: String,
        reconnect: String,
        clientSessionID: String,
        command: String?,
        height: Int,
        width: Int,
        container: String? = nil,
        containerUser: String? = nil,
        backendType: String? = nil,
        signedToken: String? = nil
    ) -> APIRequest<EmptyResponse> {
        var query = [
            URLQueryItem(name: "reconnect", value: reconnect),
            URLQueryItem(name: "client_session_id", value: clientSessionID),
        ]
        if let command, !command.isEmpty {
            query.append(URLQueryItem(name: "command", value: command))
        }
        query.append(URLQueryItem(name: "height", value: String(height)))
        query.append(URLQueryItem(name: "width", value: String(width)))
        if let container, !container.isEmpty {
            query.append(URLQueryItem(name: "container", value: container))
            if let containerUser, !containerUser.isEmpty {
                query.append(URLQueryItem(name: "container_user", value: containerUser))
            }
        }
        if let backendType {
            query.append(URLQueryItem(name: "backend_type", value: backendType))
        }
        if let signedToken {
            query.append(URLQueryItem(name: signedAppTokenQueryParameter, value: signedToken))
        }
        return APIRequest(method: .get, path: "/api/v2/workspaceagents/\(encodeURIComponent(agentID))/pty", query: query, decoding: .empty)
    }

    /// `issueReconnectingPTYSignedToken` (`api.ts:2808-2819`): a one-minute
    /// token for a PTY socket on a workspace proxy, asked of the primary.
    public static func issueReconnectingPTYSignedToken(
        _ request: IssueReconnectingPTYSignedTokenRequest,
        clientSessionID: String
    ) -> APIRequest<IssueReconnectingPTYSignedTokenResponse> {
        var apiRequest = APIRequest<IssueReconnectingPTYSignedTokenResponse>.json(
            .post, "/api/v2/applications/reconnecting-pty-signed-token", body: request
        )
        apiRequest.headers["baggage"] = "client_session_id=\(clientSessionID)"
        return apiRequest
    }

    /// `codersdk.SignedAppTokenQueryParameter` (`codersdk/client.go:78`).
    public static let signedAppTokenQueryParameter = "coder_signed_app_token_23db1dde"

    /// `getWorkspaceProxyRegions` (`api.ts:2549-2558`).
    public static func getWorkspaceProxyRegions() -> APIRequest<RegionsResponse> {
        APIRequest(method: .get, path: "/api/v2/regions")
    }

    /// `getChatsByWorkspace` (`api.ts:3232-3241`): workspace ID to latest chat ID.
    public static func getChatsByWorkspace(workspaceIDs: [String]) -> APIRequest<[String: String]> {
        APIRequest(
            method: .get,
            path: "/api/v2/chats/by-workspace",
            query: [URLQueryItem(name: "workspace_ids", value: workspaceIDs.joined(separator: ","))]
        )
    }

    /// `getWorkspaceACL` (`api.ts:2193-2201`), `GET /api/v2/workspaces/{id}/acl`.
    public static func getWorkspaceACL(workspaceID: String) -> APIRequest<WorkspaceACL> {
        APIRequest(method: .get, path: "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/acl")
    }

    /// `updateWorkspaceACL` (`api.ts:2203-2208`), `PATCH /api/v2/workspaces/{id}/acl`. 204.
    public static func updateWorkspaceACL(workspaceID: String, request: UpdateWorkspaceACL) -> APIRequest<EmptyResponse> {
        APIRequest.json(.patch, "/api/v2/workspaces/\(encodeURIComponent(workspaceID))/acl", body: request, decoding: .empty)
    }

    /// `getWorkspaceSharingSettings` (`api.ts:830-837`),
    /// `GET /api/v2/organizations/{organization}/settings/workspace-sharing`.
    /// Enterprise only: other deployments answer 404.
    public static func getWorkspaceSharingSettings(organization: String) -> APIRequest<WorkspaceSharingSettings> {
        APIRequest(method: .get, path: "/api/v2/organizations/\(encodeURIComponent(organization))/settings/workspace-sharing")
    }
}

extension AuthorizationRequest {
    /// The keys of `workspaceChecks` in the response.
    public enum WorkspacePermission {
        public static let readWorkspace = "readWorkspace"
        public static let shareWorkspace = "shareWorkspace"
        public static let updateWorkspace = "updateWorkspace"
        public static let updateWorkspaceVersion = "updateWorkspaceVersion"
        public static let deleteFailedWorkspace = "deleteFailedWorkspace"
    }

    /// `workspaceChecks` (`site/src/modules/workspaces/permissions.ts:3-45`, docs/08 section 3.5).
    public static func workspacePermissions(_ workspace: Workspace) -> AuthorizationRequest {
        let object = AuthorizationObject(resourceType: .workspace, ownerID: workspace.ownerID, resourceID: workspace.id)
        let template = AuthorizationObject(resourceType: .template, resourceID: workspace.templateID)
        return AuthorizationRequest(checks: [
            WorkspacePermission.readWorkspace: AuthorizationCheck(object: object, action: .read),
            WorkspacePermission.shareWorkspace: AuthorizationCheck(object: object, action: .share),
            WorkspacePermission.updateWorkspace: AuthorizationCheck(object: object, action: .update),
            WorkspacePermission.updateWorkspaceVersion: AuthorizationCheck(object: template, action: .update),
            WorkspacePermission.deleteFailedWorkspace: AuthorizationCheck(object: template, action: .update),
        ])
    }

    /// `createWorkspaceForUserID` for each organization, keyed by its ID
    /// (`workspacePermissionsByOrganization`, `queries/organizations.ts:381-418`).
    public static func createWorkspace(organizationIDs: Set<String>, ownerID: String) -> AuthorizationRequest {
        AuthorizationRequest(checks: Dictionary(uniqueKeysWithValues: organizationIDs.map { id in
            (id, AuthorizationCheck(
                object: AuthorizationObject(resourceType: .workspace, ownerID: ownerID, organizationID: id), action: .create
            ))
        }))
    }
}
