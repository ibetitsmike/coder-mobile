import CoderTestSupport
import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Workspace request builders")
struct WorkspacesRequestTests {
    let workspaceID = "0b6a9b2e-5d1f-4a43-9a43-1f0b0e3c2a11"
    let buildID = "7d1c3b0a-2e4f-4c5d-8e9f-0a1b2c3d4e5f"
    let agentID = "a9e8d7c6-b5a4-4321-9876-543210fedcba"
    let reconnectID = "5d0f3c1e-8a4b-4f6e-9c2d-7b1a0e9f8d6c"
    let base = "https://coder.example.com"

    @Test("getWorkspaces sends limit, offset and q in the web's order, keeping offset 0")
    func list() {
        expectGolden(
            API.getWorkspaces(q: "owner:me status:running", limit: 25, offset: 0),
            method: "GET",
            url: "\(base)/api/v2/workspaces?limit=25&offset=0&q=owner%3Ame+status%3Arunning"
        )
    }

    @Test("createWorkspace sends the version, name, values and preset (api.ts:1568-1578)")
    func create() {
        expectGolden(
            API.createWorkspace(userID: "u1", request: CreateWorkspaceRequest(
                templateVersionID: "v1", name: "web", richParameterValues: [.init(name: "region", value: "eu")], templateVersionPresetID: "p1"
            )),
            method: "POST",
            url: "\(base)/api/v2/users/u1/workspaces",
            body: #"{"name":"web","rich_parameter_values":[{"name":"region","value":"eu"}],"template_version_id":"v1","template_version_preset_id":"p1"}"#
        )
    }

    @Test("The create form's reads: presets, external sign-ins and permission by organization")
    func createReads() throws {
        expectGolden(
            API.getTemplateVersionPresets(versionID: "v1"), method: "GET", url: "\(base)/api/v2/templateversions/v1/presets"
        )
        expectGolden(
            API.getTemplateVersionExternalAuth(versionID: "v1", userID: "u1"),
            method: "GET", url: "\(base)/api/v2/templateversions/v1/external-auth?user_id=u1"
        )
        let checks = AuthorizationRequest.createWorkspace(organizationIDs: ["o1"], ownerID: "u1").checks
        #expect(checks["o1"]?.action == .create)
        #expect(checks["o1"]?.object == AuthorizationObject(resourceType: .workspace, ownerID: "u1", organizationID: "o1"))
        // A version without presets, and a preset without parameters.
        #expect(try JSONDecoder().decode([TemplateVersionPreset]?.self, from: Data("null".utf8)) == nil)
        let preset = try JSONDecoder().decode(TemplateVersionPreset.self, from: Data(#"{"ID":"p","Name":"P","Parameters":null,"Default":true}"#.utf8))
        #expect(preset.isDefault && preset.parameters.isEmpty)
    }

    @Test("getWorkspaces drops an empty q like getURLWithSearchParams")
    func listEmptyQuery() {
        expectGolden(
            API.getWorkspaces(q: "", limit: 25, offset: 50),
            method: "GET",
            url: "\(base)/api/v2/workspaces?limit=25&offset=50"
        )
    }

    @Test("getWorkspaceQuota encodes the organization and username (api.ts:2451-2460)")
    func workspaceQuota() {
        expectGolden(
            API.getWorkspaceQuota(organizationName: "coder", username: "jordan"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/coder/members/jordan/workspace-quota"
        )
        expectGolden(
            API.getWorkspaceQuota(organizationName: "org a", username: "j/k"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org%20a/members/j%2Fk/workspace-quota"
        )
    }

    @Test("getWorkspaceByOwnerAndName includes deleted workspaces")
    func byOwnerAndName() {
        expectGolden(
            API.getWorkspaceByOwnerAndName(username: "jordan", workspaceName: "coder-dev"),
            method: "GET",
            url: "\(base)/api/v2/users/jordan/workspace/coder-dev?include_deleted=true"
        )
    }

    @Test("getWorkspaceBuildByNumber polls one build")
    func buildByNumber() {
        expectGolden(
            API.getWorkspaceBuildByNumber(username: "jordan", workspaceName: "coder-dev", buildNumber: 12),
            method: "GET",
            url: "\(base)/api/v2/users/jordan/workspace/coder-dev/builds/12"
        )
    }

    @Test("startWorkspace sends transition, version and the dashboard reason")
    func start() {
        expectGolden(
            API.startWorkspace(workspaceID: workspaceID, templateVersionID: "tv-1"),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds",
            body: #"{"transition":"start","template_version_id":"tv-1","reason":"dashboard"}"#
        )
    }

    @Test("startWorkspace with debug logging and parameters")
    func startDebug() {
        expectGolden(
            API.startWorkspace(
                workspaceID: workspaceID,
                templateVersionID: "tv-1",
                logLevel: .debug,
                buildParameters: [WorkspaceBuildParameter(name: "region", value: "eu")]
            ),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds",
            body: #"{"transition":"start","template_version_id":"tv-1","reason":"dashboard","log_level":"debug","rich_parameter_values":[{"name":"region","value":"eu"}]}"#
        )
    }

    @Test("evaluateDynamicParameters posts request 1 with the owner and the old parameters as inputs")
    func evaluateDynamicParameters() {
        expectGolden(
            API.evaluateDynamicParameters(templateVersionID: "tv-1", ownerID: "owner-1"),
            method: "POST",
            url: "\(base)/api/v2/templateversions/tv-1/dynamic-parameters/evaluate",
            body: #"{"id":1,"owner_id":"owner-1","inputs":{}}"#
        )
        expectGolden(
            API.evaluateDynamicParameters(
                templateVersionID: "tv-1",
                ownerID: "owner-1",
                buildParameters: [WorkspaceBuildParameter(name: "region", value: "us"), WorkspaceBuildParameter(name: "region", value: "eu")]
            ),
            method: "POST",
            url: "\(base)/api/v2/templateversions/tv-1/dynamic-parameters/evaluate",
            body: #"{"id":1,"owner_id":"owner-1","inputs":{"region":"eu"}}"#
        )
    }

    @Test("A dynamic parameters response decodes the dialog's fields")
    func decodeDynamicParameters() throws {
        let json = #"{"id":1,"diagnostics":[],"parameters":[{"name":"size","display_name":"Disk size","description":"GB","type":"number","form_type":"input","styling":{},"mutable":true,"default_value":{"value":"","valid":false},"icon":"","options":[],"validations":[],"required":false,"order":0,"ephemeral":true,"value":{"value":"","valid":false},"diagnostics":[]}]}"#
        let response = try WireJSON.decoder.decode(DynamicParametersResponse.self, from: Data(json.utf8))
        #expect(response.parameters == [
            PreviewParameter(name: "size", displayName: "Disk size", description: "GB", ephemeral: true, formType: "input", type: "number"),
        ])
    }

    @Test("A dynamic parameters response decodes the form's validations, styling and diagnostics")
    func decodeDynamicParameterForm() throws {
        let json = #"""
        {"id":3,"diagnostics":[{"severity":"warning","summary":"Module not loaded","detail":"run init","extra":{"code":""}}],
         "parameters":[{"name":"cpu","type":"number","form_type":"input","mutable":true,
           "styling":{"placeholder":"4","disabled":false,"label":"Cores","mask_input":false},
           "validations":[{"validation_error":"Between {min} and {max}","validation_regex":null,"validation_min":2,"validation_max":16,"validation_monotonic":null}],
           "value":{"value":"20","valid":true},
           "diagnostics":[{"severity":"error","summary":"Invalid","detail":"Between 2 and 16","extra":{"code":"required"}}]}]}
        """#
        let response = try WireJSON.decoder.decode(DynamicParametersResponse.self, from: Data(json.utf8))
        #expect(response.id == 3)
        #expect(response.diagnostics == [FriendlyDiagnostic(severity: .warning, summary: "Module not loaded", detail: "run init")])
        let cpu = try #require(response.parameters.first)
        #expect(cpu.type == "number")
        #expect(cpu.styling == PreviewParameterStyling(placeholder: "4", disabled: false, label: "Cores", maskInput: false))
        #expect(cpu.validations == [PreviewParameterValidation(error: "Between {min} and {max}", min: 2, max: 16)])
        #expect(cpu.diagnostics == [FriendlyDiagnostic(severity: .error, summary: "Invalid", detail: "Between 2 and 16", code: "required")])
    }

    @Test("getWorkspaceResolveAutostart reads the workspace's resolve-autostart")
    func resolveAutostart() throws {
        expectGolden(
            API.getWorkspaceResolveAutostart(workspaceID: workspaceID),
            method: "GET",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/resolve-autostart"
        )
        let response = try WireJSON.decoder.decode(ResolveAutostartResponse.self, from: Data(#"{"parameter_mismatch":true}"#.utf8))
        #expect(response.parameterMismatch)
    }

    @Test("getWorkspaceBuildParameters reads one build's parameters")
    func buildParameters() throws {
        expectGolden(
            API.getWorkspaceBuildParameters(buildID: buildID),
            method: "GET",
            url: "\(base)/api/v2/workspacebuilds/\(buildID)/parameters"
        )
        let json = #"[{"name":"region","value":"eu"},{"name":"size","value":"20"}]"#
        let parameters = try WireJSON.decoder.decode([WorkspaceBuildParameter].self, from: Data(json.utf8))
        #expect(parameters == [WorkspaceBuildParameter(name: "region", value: "eu"), WorkspaceBuildParameter(name: "size", value: "20")])
    }

    @Test("stopWorkspace sends only the transition")
    func stop() {
        expectGolden(
            API.stopWorkspace(workspaceID: workspaceID),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds",
            body: #"{"transition":"stop"}"#
        )
    }

    @Test("deleteWorkspace sends orphan when chosen")
    func delete() {
        expectGolden(
            API.deleteWorkspace(workspaceID: workspaceID, orphan: true),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds",
            body: #"{"transition":"delete","orphan":true}"#
        )
    }

    @Test("the update start build carries the active version and empty parameters, no reason")
    func changeVersion() {
        expectGolden(
            API.changeWorkspaceVersionBuild(workspaceID: workspaceID, templateVersionID: "tv-2"),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds",
            body: #"{"transition":"start","template_version_id":"tv-2","rich_parameter_values":[]}"#
        )
    }

    @Test("cancelWorkspaceBuild sends expect_status and no body")
    func cancel() {
        expectGolden(
            API.cancelWorkspaceBuild(buildID: buildID, expectStatus: "running"),
            method: "PATCH",
            url: "\(base)/api/v2/workspacebuilds/\(buildID)/cancel?expect_status=running"
        )
        expectGolden(
            API.cancelWorkspaceBuild(buildID: buildID, expectStatus: nil),
            method: "PATCH",
            url: "\(base)/api/v2/workspacebuilds/\(buildID)/cancel"
        )
    }

    @Test("updateWorkspaceDormancy activates")
    func dormancy() {
        expectGolden(
            API.updateWorkspaceDormancy(workspaceID: workspaceID, dormant: false),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/dormant",
            body: #"{"dormant":false}"#
        )
    }

    @Test("favorite and unfavorite")
    func favorite() {
        expectGolden(API.putFavoriteWorkspace(workspaceID: workspaceID), method: "PUT", url: "\(base)/api/v2/workspaces/\(workspaceID)/favorite")
        expectGolden(API.deleteFavoriteWorkspace(workspaceID: workspaceID), method: "DELETE", url: "\(base)/api/v2/workspaces/\(workspaceID)/favorite")
    }

    @Test("putWorkspaceExtension sends the deadline as ISO 8601")
    func extend() {
        expectGolden(
            API.putWorkspaceExtension(workspaceID: workspaceID, deadline: Date(timeIntervalSince1970: 1_767_294_000)),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/extend",
            body: #"{"deadline":"2026-01-01T19:00:00Z"}"#
        )
    }

    @Test("putWorkspaceAutostart sends a schedule or an empty schedule")
    func autostart() {
        expectGolden(
            API.putWorkspaceAutostart(workspaceID: workspaceID, schedule: "CRON_TZ=UTC 30 09 * * 1-5"),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/autostart",
            body: #"{"schedule":"CRON_TZ=UTC 30 09 * * 1-5"}"#
        )
        expectGolden(
            API.putWorkspaceAutostart(workspaceID: workspaceID, schedule: ""),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/autostart",
            body: #"{"schedule":""}"#
        )
    }

    @Test("putWorkspaceAutostop sends a TTL or null")
    func autostop() {
        expectGolden(
            API.putWorkspaceAutostop(workspaceID: workspaceID, ttlMs: 7_200_000),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/ttl",
            body: #"{"ttl_ms":7200000}"#
        )
        expectGolden(
            API.putWorkspaceAutostop(workspaceID: workspaceID, ttlMs: nil),
            method: "PUT",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/ttl",
            body: #"{"ttl_ms":null}"#
        )
    }

    @Test("templates and template versions")
    func templates() {
        expectGolden(API.getTemplate(templateID: "t-1"), method: "GET", url: "\(base)/api/v2/templates/t-1")
        expectGolden(API.getTemplates(), method: "GET", url: "\(base)/api/v2/templates")
        expectGolden(API.getTemplateVersion(versionID: "tv-2"), method: "GET", url: "\(base)/api/v2/templateversions/tv-2")
    }

    @Test("A page of workspace builds sends limit and offset, offset 0 included")
    func workspaceBuildsPage() {
        expectGolden(
            API.getWorkspaceBuilds(workspaceID: workspaceID, limit: 25, offset: 25),
            method: "GET",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds?limit=25&offset=25"
        )
        expectGolden(
            API.getWorkspaceBuilds(workspaceID: workspaceID, limit: 25, offset: 0),
            method: "GET",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/builds?limit=25&offset=0"
        )
    }

    @Test("build logs: follow first, then after")
    func buildLogs() {
        expectGolden(
            API.watchBuildLogsByBuildID(buildID: buildID, after: -1),
            method: "GET",
            url: "\(base)/api/v2/workspacebuilds/\(buildID)/logs?follow=true&after=-1"
        )
        expectGolden(API.getWorkspaceBuild(buildID: buildID), method: "GET", url: "\(base)/api/v2/workspacebuilds/\(buildID)")
        expectGolden(API.getWorkspaceBuildLogs(buildID: buildID), method: "GET", url: "\(base)/api/v2/workspacebuilds/\(buildID)/logs")
        expectGolden(API.workspaceBuildTimings(buildID: buildID), method: "GET", url: "\(base)/api/v2/workspacebuilds/\(buildID)/timings")
    }

    @Test("agent metadata, ports and regions")
    func agent() {
        expectGolden(API.watchAgentMetadata(agentID: agentID), method: "GET", url: "\(base)/api/v2/workspaceagents/\(agentID)/watch-metadata-ws")
        expectGolden(
            API.watchWorkspaceAgentLogs(agentID: agentID, after: 0),
            method: "GET",
            url: "\(base)/api/v2/workspaceagents/\(agentID)/logs?follow=true&after=0"
        )
        expectGolden(API.getAgentListeningPorts(agentID: agentID), method: "GET", url: "\(base)/api/v2/workspaceagents/\(agentID)/listening-ports")
        expectGolden(API.getWorkspaceAgentSharedPorts(workspaceID: workspaceID), method: "GET", url: "\(base)/api/v2/workspaces/\(workspaceID)/port-share")
        expectGolden(API.getDeploymentSSHConfig(), method: "GET", url: "\(base)/api/v2/deployment/ssh")
        expectGolden(API.getWorkspaceProxyRegions(), method: "GET", url: "\(base)/api/v2/regions")
        expectGolden(API.getWorkspaceAgentLogs(agentID: agentID), method: "GET", url: "\(base)/api/v2/workspaceagents/\(agentID)/logs")
    }

    @Test("reportWorkspaceBuildDebugClick posts the click ID")
    func debugClick() {
        let buildID = "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b"
        let clickID = "0b7e8f9a-1c2d-4e3f-9a8b-7c6d5e4f3a2b"
        expectGolden(
            API.reportWorkspaceBuildDebugClick(buildID: buildID, request: WorkspaceBuildDebugEventRequest(id: clickID)),
            method: "POST",
            url: "\(base)/api/v2/workspacebuilds/\(buildID)/debug-events",
            body: #"{"id":"\#(clickID)"}"#
        )
    }

    @Test("The workspace ACL reads, a role change sends only the changed map, and the sharing setting is per organization")
    func sharing() {
        let userID = "3c4d5e6f-7a8b-4c9d-8e1f-2a3b4c5d6e7f"
        expectGolden(API.getWorkspaceACL(workspaceID: workspaceID), method: "GET", url: "\(base)/api/v2/workspaces/\(workspaceID)/acl")
        expectGolden(
            API.updateWorkspaceACL(workspaceID: workspaceID, request: UpdateWorkspaceACL(userRoles: [userID: .admin])),
            method: "PATCH",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/acl",
            body: #"{"user_roles":{"\#(userID)":"admin"}}"#
        )
        expectGolden(
            API.updateWorkspaceACL(workspaceID: workspaceID, request: UpdateWorkspaceACL(groupRoles: [userID: WorkspaceRole.none])),
            method: "PATCH",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/acl",
            body: #"{"group_roles":{"\#(userID)":""}}"#
        )
        expectGolden(
            API.getWorkspaceSharingSettings(organization: "default"),
            method: "GET",
            url: "\(base)/api/v2/organizations/default/settings/workspace-sharing"
        )
    }

    @Test("A port share is a POST of the agent, port, level and protocol; stopping it is a DELETE with the agent and port")
    func portShares() {
        expectGolden(
            API.upsertWorkspaceAgentSharedPort(
                workspaceID: workspaceID,
                request: UpsertWorkspaceAgentPortShareRequest(agentName: "main", port: 8080, shareLevel: .authenticated, shareProtocol: .https)
            ),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/port-share",
            body: #"{"agent_name":"main","port":8080,"protocol":"https","share_level":"authenticated"}"#
        )
        expectGolden(
            API.deleteWorkspaceAgentSharedPort(workspaceID: workspaceID, request: DeleteWorkspaceAgentPortShareRequest(agentName: "main", port: 8080)),
            method: "DELETE",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/port-share",
            body: #"{"agent_name":"main","port":8080}"#
        )
    }

    @Test("postWorkspaceUsage reports the terminal app")
    func usage() {
        expectGolden(
            API.postWorkspaceUsage(workspaceID: workspaceID, request: PostWorkspaceUsageRequest(agentID: agentID, appName: "reconnecting-pty")),
            method: "POST",
            url: "\(base)/api/v2/workspaces/\(workspaceID)/usage",
            body: #"{"agent_id":"\#(agentID)","app_name":"reconnecting-pty"}"#
        )
    }

    @Test("The PTY URL keeps terminalWebsocketUrl's parameter order and omits empty options")
    func pty() {
        expectGolden(
            API.workspaceAgentPTY(agentID: agentID, reconnect: reconnectID, clientSessionID: "abc123", command: nil, height: 24, width: 80),
            method: "GET",
            url: "\(base)/api/v2/workspaceagents/\(agentID)/pty?reconnect=\(reconnectID)&client_session_id=abc123&height=24&width=80"
        )
        expectGolden(
            API.workspaceAgentPTY(
                agentID: agentID, reconnect: reconnectID, clientSessionID: "abc123", command: "htop -d 10",
                height: 40, width: 120, container: "dev", containerUser: "root"
            ),
            method: "GET",
            url: "\(base)/api/v2/workspaceagents/\(agentID)/pty?reconnect=\(reconnectID)&client_session_id=abc123&command=htop+-d+10&height=40&width=120&container=dev&container_user=root"
        )
        expectGolden(
            API.workspaceAgentPTY(agentID: agentID, reconnect: reconnectID, clientSessionID: "s", command: "", height: 1, width: 2, containerUser: "root"),
            method: "GET",
            url: "\(base)/api/v2/workspaceagents/\(agentID)/pty?reconnect=\(reconnectID)&client_session_id=s&height=1&width=2"
        )
    }

    @Test("A proxy's PTY URL ends with the signed token, which the primary issues")
    func proxyPTY() {
        expectGolden(
            API.workspaceAgentPTY(
                agentID: agentID, reconnect: reconnectID, clientSessionID: "abc123", command: nil, height: 24, width: 80, signedToken: "jwt"
            ),
            method: "GET",
            url: "\(base)/api/v2/workspaceagents/\(agentID)/pty?reconnect=\(reconnectID)&client_session_id=abc123&height=24&width=80&coder_signed_app_token_23db1dde=jwt"
        )
        expectGolden(
            API.issueReconnectingPTYSignedToken(
                IssueReconnectingPTYSignedTokenRequest(url: "wss://sydney.example.com/api/v2/workspaceagents/\(agentID)/pty", agentID: agentID),
                clientSessionID: "abc123"
            ),
            method: "POST",
            url: "\(base)/api/v2/applications/reconnecting-pty-signed-token",
            body: #"{"url":"wss://sydney.example.com/api/v2/workspaceagents/\#(agentID)/pty","agentID":"\#(agentID)"}"#,
            headers: ["baggage": "client_session_id=abc123"]
        )
    }

    @Test("A proxy's socket handshake carries no credential")
    func foreignHandshake() async throws {
        let client = APIClient(baseURL: goldenBaseURL, credentials: nil)
        let request = client.foreignWebSocketRequest(
            API.workspaceAgentPTY(agentID: agentID, reconnect: "r", clientSessionID: "s", command: nil, height: 1, width: 2, signedToken: "jwt"),
            baseURL: URL(string: "https://sydney.example.com/")!
        )
        #expect(request.url?.absoluteString.hasPrefix("wss://sydney.example.com/api/v2/workspaceagents/\(agentID)/pty?") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Coder-Session-Token") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("CoderIOS/") == true)
        #expect(!request.httpShouldHandleCookies)
    }

    @Test("getChatsByWorkspace joins the IDs with commas")
    func chatsByWorkspace() {
        expectGolden(
            API.getChatsByWorkspace(workspaceIDs: ["a", "b"]),
            method: "GET",
            url: "\(base)/api/v2/chats/by-workspace?workspace_ids=a%2Cb"
        )
    }

    @Test("workspacePermissions sends the five workspaceChecks")
    func permissions() throws {
        let workspace = try Fixture.decode(Workspace.self, "workspace-detail")
        let object = #"{"resource_type":"workspace","resource_id":"\#(workspace.id)","owner_id":"\#(workspace.ownerID)"}"#
        let template = #"{"resource_type":"template","resource_id":"\#(workspace.templateID)"}"#
        expectGolden(
            API.checkAuthorization(.workspacePermissions(workspace)),
            method: "POST",
            url: "\(base)/api/v2/authcheck",
            body: #"{"checks":{"readWorkspace":{"object":\#(object),"action":"read"},"shareWorkspace":{"object":\#(object),"action":"share"},"updateWorkspace":{"object":\#(object),"action":"update"},"updateWorkspaceVersion":{"object":\#(template),"action":"update"},"deleteFailedWorkspace":{"object":\#(template),"action":"update"}}}"#
        )
    }
}
