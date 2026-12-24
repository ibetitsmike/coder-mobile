import CoderAPI
import CoderModels
import Foundation

/// The requests the new chat page makes (docs/06 section 8.1 and 8.8), as
/// closures so tests and the screen harness can record them.
public struct NewChatService: Sendable {
    public var organizations: @Sendable () async throws -> [Organization]
    public var entitlements: @Sendable () async throws -> Entitlements
    /// `permittedOrganizations` (`queries/organizations.ts:308-326`): the
    /// organizations that pass the check, from their own fetch.
    public var permittedOrganizations: @Sendable (AuthorizationCheck) async throws -> [Organization]
    public var projects: @Sendable () async throws -> [ChatProject]
    public var workspaces: @Sendable () async throws -> WorkspacesResponse
    public var mcpServers: @Sendable (_ organizationID: String) async throws -> [MCPServerConfig]
    public var models: @Sendable (_ organizationID: String) async throws -> OrganizationChatModelsResponse
    public var modelOverrides: @Sendable (_ organizationID: String) async throws -> UserChatPersonalModelOverridesResponse
    public var uploadFile: @Sendable (_ organizationID: String, _ name: String, _ contentType: String, Data) async throws -> UploadChatFileResponse
    public var createChat: @Sendable (CreateChatRequest) async throws -> Chat
    public var uploadWorkspaceFile: @Sendable (_ chatID: String, _ name: String, _ contentType: String, Data, _ progress: @escaping @Sendable (_ fraction: Double) -> Void) async throws -> UploadChatWorkspaceFileResponse
    public var startWorkspace: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    public var sendMessage: @Sendable (_ chatID: String, CreateChatMessageRequest) async throws -> Void
    public var archiveChat: @Sendable (_ chatID: String) async throws -> Void
    /// The "/" menu's skill lists; a new chat has no commands.
    public var skills: ComposerSlashService
    /// The setup notice above the composer (docs/06 section 8.5).
    public var setup: AgentSetupService
    /// The send key preference (`AgentChatInput.tsx:383-387`).
    public var preferences: @Sendable () async throws -> UserPreferenceSettings
    /// The build and log behind "Debug with Coder Agents".
    public var workspaceBuild: @Sendable (_ buildID: String) async throws -> WorkspaceBuild
    public var workspaceBuildLogs: @Sendable (_ buildID: String) async throws -> [ProvisionerJobLog]

    public init(
        organizations: @escaping @Sendable () async throws -> [Organization],
        permittedOrganizations: @escaping @Sendable (AuthorizationCheck) async throws -> [Organization],
        projects: @escaping @Sendable () async throws -> [ChatProject],
        workspaces: @escaping @Sendable () async throws -> WorkspacesResponse,
        mcpServers: @escaping @Sendable (String) async throws -> [MCPServerConfig],
        models: @escaping @Sendable (String) async throws -> OrganizationChatModelsResponse,
        modelOverrides: @escaping @Sendable (String) async throws -> UserChatPersonalModelOverridesResponse,
        uploadFile: @escaping @Sendable (String, String, String, Data) async throws -> UploadChatFileResponse,
        createChat: @escaping @Sendable (CreateChatRequest) async throws -> Chat,
        uploadWorkspaceFile: @escaping @Sendable (String, String, String, Data, @escaping @Sendable (Double) -> Void) async throws -> UploadChatWorkspaceFileResponse,
        sendMessage: @escaping @Sendable (String, CreateChatMessageRequest) async throws -> Void,
        archiveChat: @escaping @Sendable (String) async throws -> Void,
        skills: ComposerSlashService = ComposerSlashService(),
        entitlements: @escaping @Sendable () async throws -> Entitlements = { .unlicensed },
        setup: AgentSetupService = .member,
        preferences: @escaping @Sendable () async throws -> UserPreferenceSettings = { throw CancellationError() },
        workspaceBuild: @escaping @Sendable (String) async throws -> WorkspaceBuild = { _ in throw CancellationError() },
        workspaceBuildLogs: @escaping @Sendable (String) async throws -> [ProvisionerJobLog] = { _ in throw CancellationError() },
        startWorkspace: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw CancellationError() }
    ) {
        self.startWorkspace = startWorkspace
        self.setup = setup
        self.preferences = preferences
        self.workspaceBuild = workspaceBuild
        self.workspaceBuildLogs = workspaceBuildLogs
        self.entitlements = entitlements
        self.organizations = organizations
        self.permittedOrganizations = permittedOrganizations
        self.projects = projects
        self.workspaces = workspaces
        self.mcpServers = mcpServers
        self.models = models
        self.modelOverrides = modelOverrides
        self.uploadFile = uploadFile
        self.createChat = createChat
        self.uploadWorkspaceFile = uploadWorkspaceFile
        self.sendMessage = sendMessage
        self.archiveChat = archiveChat
        self.skills = skills
    }

    public static func live(client: APIClient) -> NewChatService {
        NewChatService(
            organizations: { try await client.send(API.getOrganizations()) },
            permittedOrganizations: { check in
                let organizations = try await client.send(API.getOrganizations())
                guard !organizations.isEmpty else { return [] }
                var checks: [String: AuthorizationCheck] = [:]
                for organization in organizations {
                    var orgCheck = check
                    orgCheck.object.organizationID = organization.id
                    checks[organization.id] = orgCheck
                }
                let response = try await client.send(API.checkAuthorization(AuthorizationRequest(checks: checks)))
                return organizations.filter { response[$0.id] == true }
            },
            projects: { try await client.send(API.getChatProjects()) },
            workspaces: { try await client.send(API.getWorkspaces(q: "owner:me", limit: 0)) },
            mcpServers: { try await client.send(API.getMCPServerConfigs(organizationID: $0)) },
            models: { try await client.send(API.getChatModels(organizationID: $0)) },
            modelOverrides: { try await client.send(API.getUserChatPersonalModelOverrides(organizationID: $0)) },
            uploadFile: { organizationID, name, type, data in
                try await client.send(API.uploadChatFile(organizationID: organizationID, fileName: name, contentType: type, data: data))
            },
            createChat: { try await client.send(API.createChat(request: $0)) },
            uploadWorkspaceFile: { chatID, name, type, data, progress in
                try await client.send(
                    API.uploadChatWorkspaceFile(chatID: chatID, fileName: name, contentType: type, data: data),
                    onBodySent: uploadPercentReporter(total: data.count, progress)
                )
            },
            sendMessage: { chatID, request in _ = try await client.send(API.createChatMessage(chatID: chatID, request: request)) },
            archiveChat: { chatID in _ = try await client.send(API.updateChat(chatID: chatID, request: UpdateChatRequest(archived: true))) },
            skills: .skills(client: client),
            entitlements: { try await client.getEntitlements() },
            setup: .live(client: client),
            preferences: { try await client.send(API.getUserPreferenceSettings()) },
            workspaceBuild: { try await client.send(API.getWorkspaceBuild(buildID: $0)) },
            workspaceBuildLogs: { try await client.send(API.getWorkspaceBuildLogs(buildID: $0)) },
            startWorkspace: { try await client.send(API.startWorkspace(workspaceID: $0, templateVersionID: $1)) }
        )
    }
}
