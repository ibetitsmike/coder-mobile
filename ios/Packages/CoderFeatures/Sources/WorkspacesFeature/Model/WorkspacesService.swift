import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import PortsFeature

/// The requests behind the Workspaces tab (docs/08), as closures so the
/// screen harness and tests run without a network.
public struct WorkspacesService: Sendable {
    // List and detail.
    public var workspaces: @Sendable (_ q: String, _ limit: Int, _ offset: Int) async throws -> WorkspacesResponse
    public var workspace: @Sendable (_ owner: String, _ name: String) async throws -> Workspace
    public var watchWorkspace: @Sendable (_ workspaceID: String) -> AsyncStream<RealtimeEvent>
    public var chatsByWorkspace: @Sendable (_ workspaceIDs: [String]) async throws -> [String: String]
    public var chat: @Sendable (_ chatID: String) async throws -> Chat
    public var permissions: @Sendable (_ workspace: Workspace) async throws -> AuthorizationResponse
    public var template: @Sendable (_ templateID: String) async throws -> Template
    public var templates: @Sendable () async throws -> [Template]
    public var templateVersion: @Sendable (_ versionID: String) async throws -> TemplateVersion
    /// `getDynamicParameters` with no build parameters.
    public var dynamicParameters: @Sendable (_ templateVersionID: String, _ ownerID: String) async throws -> DynamicParametersResponse
    public var regions: @Sendable () async throws -> RegionsResponse
    public var entitlements: @Sendable () async throws -> Entitlements
    /// `getWorkspaceResolveAutostart`, for the autostart notice.
    public var resolveAutostart: @Sendable (_ workspaceID: String) async throws -> ResolveAutostartResponse
    /// One build's parameter values.
    public var buildParameters: @Sendable (_ buildID: String) async throws -> [WorkspaceBuildParameter]
    /// `getDynamicParameters` with the given values as inputs.
    public var evaluateParameters: @Sendable (
        _ templateVersionID: String, _ ownerID: String, _ values: [WorkspaceBuildParameter]
    ) async throws -> DynamicParametersResponse

    // Creating a workspace.
    public var presets: @Sendable (_ templateVersionID: String) async throws -> [TemplateVersionPreset]
    public var externalAuth: @Sendable (_ templateVersionID: String, _ userID: String) async throws -> [TemplateVersionExternalAuth]
    /// The organizations of `organizationIDs` the user may create a
    /// workspace of their own in.
    public var creatableOrganizations: @Sendable (_ organizationIDs: Set<String>, _ userID: String) async throws -> Set<String>
    public var createWorkspace: @Sendable (_ userID: String, CreateWorkspaceRequest) async throws -> Workspace

    // Builds.
    public var build: @Sendable (_ owner: String, _ name: String, _ number: Int) async throws -> WorkspaceBuild
    /// A page of the build history, newest first.
    public var builds: @Sendable (_ workspaceID: String, _ limit: Int, _ offset: Int) async throws -> [WorkspaceBuild]
    public var start: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    /// A start with `rich_parameter_values`, as the parameters form sends it.
    public var startWithParameters: @Sendable (
        _ workspaceID: String, _ templateVersionID: String, _ values: [WorkspaceBuildParameter]
    ) async throws -> WorkspaceBuild
    public var stop: @Sendable (_ workspaceID: String) async throws -> WorkspaceBuild
    public var delete: @Sendable (_ workspaceID: String, _ orphan: Bool?) async throws -> WorkspaceBuild
    public var changeVersion: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    public var cancel: @Sendable (_ buildID: String, _ expectStatus: String?) async throws -> Void
    public var activate: @Sendable (_ workspaceID: String) async throws -> Workspace
    public var setFavorite: @Sendable (_ workspaceID: String, _ favorite: Bool) async throws -> Void
    public var extend: @Sendable (_ workspaceID: String, _ deadline: Date) async throws -> Void
    public var setAutostart: @Sendable (_ workspaceID: String, _ schedule: String) async throws -> Void
    public var setAutostop: @Sendable (_ workspaceID: String, _ ttlMs: Int64?) async throws -> Void
    /// The "Debug with Coder Agents" click, for telemetry.
    public var reportBuildDebugClick: @Sendable (_ buildID: String, _ clickID: String) async throws -> Void

    // Logs and agent data.
    public var buildLogs: @Sendable (_ buildID: String) async throws -> [ProvisionerJobLog]
    public var watchBuildLogs: @Sendable (_ buildID: String, _ after: @escaping @Sendable () async -> Int64?) -> AsyncStream<RealtimeEvent>
    public var agentLogs: @Sendable (_ agentID: String) async throws -> [WorkspaceAgentLog]
    /// Each frame is an array of `WorkspaceAgentLog`.
    public var watchAgentLogs: @Sendable (_ agentID: String, _ after: @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent>
    public var timings: @Sendable (_ buildID: String) async throws -> WorkspaceBuildTimings
    public var watchAgentMetadata: @Sendable (_ agentID: String) -> AsyncStream<RealtimeEvent>
    public var listeningPorts: @Sendable (_ agentID: String) async throws -> WorkspaceAgentListeningPortsResponse
    public var acl: @Sendable (_ workspaceID: String) async throws -> WorkspaceACL
    public var updateACL: @Sendable (_ workspaceID: String, UpdateWorkspaceACL) async throws -> Void
    public var sharingSettings: @Sendable (_ organizationID: String) async throws -> WorkspaceSharingSettings
    public var members: @Sendable (_ organizationID: String) async throws -> [OrganizationMemberWithUserData]
    public var groups: @Sendable (_ organizationID: String) async throws -> [Group]
    /// Whether the user may list the deployment's users (`viewAllUsers`).
    public var canViewUsers: @Sendable () async throws -> Bool = { false }
    /// The users that match a search.
    public var users: @Sendable (_ search: String) async throws -> [MinimalUser] = { _ in [] }
    /// The Ports sheet's requests.
    public var ports: PortsService

    public init(
        workspaces: @escaping @Sendable (String, Int, Int) async throws -> WorkspacesResponse,
        workspace: @escaping @Sendable (String, String) async throws -> Workspace,
        watchWorkspace: @escaping @Sendable (String) -> AsyncStream<RealtimeEvent> = { _ in AsyncStream { $0.finish() } },
        chatsByWorkspace: @escaping @Sendable ([String]) async throws -> [String: String] = { _ in [:] },
        chat: @escaping @Sendable (String) async throws -> Chat = { _ in throw URLError(.unsupportedURL) },
        permissions: @escaping @Sendable (Workspace) async throws -> AuthorizationResponse = { _ in [:] },
        template: @escaping @Sendable (String) async throws -> Template = { _ in throw URLError(.unsupportedURL) },
        templates: @escaping @Sendable () async throws -> [Template] = { [] },
        templateVersion: @escaping @Sendable (String) async throws -> TemplateVersion = { _ in throw URLError(.unsupportedURL) },
        dynamicParameters: @escaping @Sendable (String, String) async throws -> DynamicParametersResponse = { _, _ in
            DynamicParametersResponse(id: 1, parameters: [])
        },
        regions: @escaping @Sendable () async throws -> RegionsResponse = { RegionsResponse(regions: []) },
        entitlements: @escaping @Sendable () async throws -> Entitlements = { .unlicensed },
        resolveAutostart: @escaping @Sendable (String) async throws -> ResolveAutostartResponse = { _ in
            ResolveAutostartResponse(parameterMismatch: false)
        },
        buildParameters: @escaping @Sendable (String) async throws -> [WorkspaceBuildParameter] = { _ in [] },
        evaluateParameters: @escaping @Sendable (String, String, [WorkspaceBuildParameter]) async throws -> DynamicParametersResponse = { _, _, _ in
            DynamicParametersResponse(id: 1, parameters: [])
        },
        presets: @escaping @Sendable (String) async throws -> [TemplateVersionPreset] = { _ in [] },
        externalAuth: @escaping @Sendable (String, String) async throws -> [TemplateVersionExternalAuth] = { _, _ in [] },
        creatableOrganizations: @escaping @Sendable (Set<String>, String) async throws -> Set<String> = { _, _ in [] },
        createWorkspace: @escaping @Sendable (String, CreateWorkspaceRequest) async throws -> Workspace = { _, _ in
            throw URLError(.unsupportedURL)
        },
        build: @escaping @Sendable (String, String, Int) async throws -> WorkspaceBuild = { _, _, _ in throw URLError(.unsupportedURL) },
        builds: @escaping @Sendable (String, Int, Int) async throws -> [WorkspaceBuild] = { _, _, _ in [] },
        start: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw URLError(.unsupportedURL) },
        startWithParameters: @escaping @Sendable (String, String, [WorkspaceBuildParameter]) async throws -> WorkspaceBuild = { _, _, _ in
            throw URLError(.unsupportedURL)
        },
        stop: @escaping @Sendable (String) async throws -> WorkspaceBuild = { _ in throw URLError(.unsupportedURL) },
        delete: @escaping @Sendable (String, Bool?) async throws -> WorkspaceBuild = { _, _ in throw URLError(.unsupportedURL) },
        changeVersion: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw URLError(.unsupportedURL) },
        cancel: @escaping @Sendable (String, String?) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        activate: @escaping @Sendable (String) async throws -> Workspace = { _ in throw URLError(.unsupportedURL) },
        setFavorite: @escaping @Sendable (String, Bool) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        extend: @escaping @Sendable (String, Date) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        setAutostart: @escaping @Sendable (String, String) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        setAutostop: @escaping @Sendable (String, Int64?) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        reportBuildDebugClick: @escaping @Sendable (String, String) async throws -> Void = { _, _ in },
        buildLogs: @escaping @Sendable (String) async throws -> [ProvisionerJobLog] = { _ in [] },
        watchBuildLogs: @escaping @Sendable (String, @escaping @Sendable () async -> Int64?) -> AsyncStream<RealtimeEvent> = { _, _ in AsyncStream { $0.finish() } },
        agentLogs: @escaping @Sendable (String) async throws -> [WorkspaceAgentLog] = { _ in [] },
        watchAgentLogs: @escaping @Sendable (String, @escaping @Sendable () async -> Int64) -> AsyncStream<RealtimeEvent> = { _, _ in AsyncStream { $0.finish() } },
        timings: @escaping @Sendable (String) async throws -> WorkspaceBuildTimings = { _ in WorkspaceBuildTimings() },
        watchAgentMetadata: @escaping @Sendable (String) -> AsyncStream<RealtimeEvent> = { _ in AsyncStream { $0.finish() } },
        listeningPorts: @escaping @Sendable (String) async throws -> WorkspaceAgentListeningPortsResponse = { _ in throw URLError(.unsupportedURL) },
        acl: @escaping @Sendable (String) async throws -> WorkspaceACL = { _ in throw URLError(.unsupportedURL) },
        updateACL: @escaping @Sendable (String, UpdateWorkspaceACL) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        sharingSettings: @escaping @Sendable (String) async throws -> WorkspaceSharingSettings = { _ in throw URLError(.unsupportedURL) },
        members: @escaping @Sendable (String) async throws -> [OrganizationMemberWithUserData] = { _ in [] },
        groups: @escaping @Sendable (String) async throws -> [Group] = { _ in [] },
        ports: PortsService = PortsService()
    ) {
        self.workspaces = workspaces
        self.workspace = workspace
        self.watchWorkspace = watchWorkspace
        self.chatsByWorkspace = chatsByWorkspace
        self.chat = chat
        self.permissions = permissions
        self.template = template
        self.templates = templates
        self.templateVersion = templateVersion
        self.dynamicParameters = dynamicParameters
        self.regions = regions
        self.entitlements = entitlements
        self.resolveAutostart = resolveAutostart
        self.buildParameters = buildParameters
        self.evaluateParameters = evaluateParameters
        self.presets = presets
        self.externalAuth = externalAuth
        self.creatableOrganizations = creatableOrganizations
        self.createWorkspace = createWorkspace
        self.build = build
        self.builds = builds
        self.start = start
        self.startWithParameters = startWithParameters
        self.stop = stop
        self.delete = delete
        self.changeVersion = changeVersion
        self.cancel = cancel
        self.activate = activate
        self.setFavorite = setFavorite
        self.extend = extend
        self.setAutostart = setAutostart
        self.setAutostop = setAutostop
        self.reportBuildDebugClick = reportBuildDebugClick
        self.buildLogs = buildLogs
        self.watchBuildLogs = watchBuildLogs
        self.agentLogs = agentLogs
        self.watchAgentLogs = watchAgentLogs
        self.timings = timings
        self.watchAgentMetadata = watchAgentMetadata
        self.listeningPorts = listeningPorts
        self.acl = acl
        self.updateACL = updateACL
        self.sharingSettings = sharingSettings
        self.members = members
        self.groups = groups
        self.ports = ports
    }

    public static func live(client: APIClient) -> WorkspacesService {
        var service = WorkspacesService(
            workspaces: { q, limit, offset in try await client.send(API.getWorkspaces(q: q, limit: limit, offset: offset)) },
            workspace: { owner, name in try await client.send(API.getWorkspaceByOwnerAndName(username: owner, workspaceName: name)) },
            watchWorkspace: { ReconnectingSocket(client: client, request: API.watchWorkspace(workspaceID: $0)).events() },
            chatsByWorkspace: { try await client.send(API.getChatsByWorkspace(workspaceIDs: $0)) },
            chat: { try await client.send(API.getChat(chatID: $0)) },
            permissions: { try await client.send(API.checkAuthorization(.workspacePermissions($0))) },
            template: { try await client.send(API.getTemplate(templateID: $0)) },
            templates: { try await client.send(API.getTemplates()) },
            templateVersion: { try await client.send(API.getTemplateVersion(versionID: $0)) },
            dynamicParameters: { version, owner in
                try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: owner))
            },
            regions: { try await client.send(API.getWorkspaceProxyRegions()) },
            entitlements: { try await client.getEntitlements() },
            resolveAutostart: { try await client.send(API.getWorkspaceResolveAutostart(workspaceID: $0)) },
            buildParameters: { try await client.send(API.getWorkspaceBuildParameters(buildID: $0)) },
            evaluateParameters: { version, owner, values in
                try await client.send(API.evaluateDynamicParameters(templateVersionID: version, ownerID: owner, buildParameters: values))
            },
            presets: { try await client.send(API.getTemplateVersionPresets(versionID: $0)) ?? [] },
            externalAuth: { try await client.send(API.getTemplateVersionExternalAuth(versionID: $0, userID: $1)) },
            creatableOrganizations: { ids, userID in
                guard !ids.isEmpty else { return [] }
                let allowed = try await client.send(API.checkAuthorization(.createWorkspace(organizationIDs: ids, ownerID: userID)))
                return ids.filter { allowed[$0] == true }
            },
            createWorkspace: { try await client.send(API.createWorkspace(userID: $0, request: $1)) },
            build: { owner, name, number in
                try await client.send(API.getWorkspaceBuildByNumber(username: owner, workspaceName: name, buildNumber: number))
            },
            builds: { id, limit, offset in try await client.send(API.getWorkspaceBuilds(workspaceID: id, limit: limit, offset: offset)) },
            start: { id, version in try await client.send(API.startWorkspace(workspaceID: id, templateVersionID: version)) },
            startWithParameters: { id, version, values in
                try await client.send(API.startWorkspace(workspaceID: id, templateVersionID: version, buildParameters: values))
            },
            stop: { try await client.send(API.stopWorkspace(workspaceID: $0)) },
            delete: { try await client.send(API.deleteWorkspace(workspaceID: $0, orphan: $1)) },
            changeVersion: { id, version in
                try await client.send(API.changeWorkspaceVersionBuild(workspaceID: id, templateVersionID: version))
            },
            cancel: { buildID, expect in _ = try await client.send(API.cancelWorkspaceBuild(buildID: buildID, expectStatus: expect)) },
            activate: { try await client.send(API.updateWorkspaceDormancy(workspaceID: $0, dormant: false)) },
            setFavorite: { id, favorite in
                _ = try await client.send(favorite ? API.putFavoriteWorkspace(workspaceID: id) : API.deleteFavoriteWorkspace(workspaceID: id))
            },
            extend: { id, deadline in _ = try await client.send(API.putWorkspaceExtension(workspaceID: id, deadline: deadline)) },
            setAutostart: { id, schedule in _ = try await client.send(API.putWorkspaceAutostart(workspaceID: id, schedule: schedule)) },
            setAutostop: { id, ttlMs in _ = try await client.send(API.putWorkspaceAutostop(workspaceID: id, ttlMs: ttlMs)) },
            reportBuildDebugClick: { buildID, clickID in
                _ = try await client.send(API.reportWorkspaceBuildDebugClick(buildID: buildID, request: WorkspaceBuildDebugEventRequest(id: clickID)))
            },
            buildLogs: { try await client.send(API.getWorkspaceBuildLogs(buildID: $0)) },
            watchBuildLogs: { buildID, after in
                ReconnectingSocket(client: client, makeRequest: { API.watchBuildLogsByBuildID(buildID: buildID, after: await after()) }).events()
            },
            agentLogs: { try await client.send(API.getWorkspaceAgentLogs(agentID: $0)) },
            watchAgentLogs: { agentID, after in
                ReconnectingSocket(client: client, makeRequest: { API.watchWorkspaceAgentLogs(agentID: agentID, after: await after()) }).events()
            },
            timings: { try await client.send(API.workspaceBuildTimings(buildID: $0)) },
            watchAgentMetadata: { ReconnectingSocket(client: client, request: API.watchAgentMetadata(agentID: $0)).events() },
            listeningPorts: { try await client.send(API.getAgentListeningPorts(agentID: $0)) },
            acl: { try await client.send(API.getWorkspaceACL(workspaceID: $0)) },
            updateACL: { id, request in _ = try await client.send(API.updateWorkspaceACL(workspaceID: id, request: request)) },
            sharingSettings: { try await client.send(API.getWorkspaceSharingSettings(organization: $0)) },
            members: { try await client.send(API.getOrganizationPaginatedMembers(organization: $0, limit: 0)).members },
            groups: { try await client.send(API.getGroupsByOrganization(organization: $0)) },
            ports: .live(client: client)
        )
        service.canViewUsers = {
            try await client.send(API.checkAuthorization(.viewAllUsers))[AuthorizationRequest.viewAllUsersKey] ?? false
        }
        service.users = { try await client.send(API.getUsers(q: $0, limit: 25)).users }
        return service
    }
}
