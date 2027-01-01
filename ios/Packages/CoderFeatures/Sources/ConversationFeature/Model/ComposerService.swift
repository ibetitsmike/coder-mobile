import CoderAPI
import CoderModels
import Foundation

/// The requests the composer and the interactive cards make (docs/04
/// sections 2.4, 3.3, 3.4, 4, 5 and 9), as closures so tests and the screen
/// harness can record them.
public struct ComposerService: Sendable {
    /// Returns the reply's IDs, or nil when the reply cannot be decoded.
    public var sendMessage: @Sendable (CreateChatMessageRequest) async throws -> CreateChatMessageResponse?
    public var editMessage: @Sendable (_ messageID: Int64, EditChatMessageRequest) async throws -> Void
    public var interrupt: @Sendable () async throws -> Chat
    public var deleteQueued: @Sendable (_ queuedMessageID: Int64) async throws -> Void
    public var promoteQueued: @Sendable (_ queuedMessageID: Int64) async throws -> Void
    public var editQueued: @Sendable (_ queuedMessageID: Int64, EditChatQueuedMessageRequest) async throws -> Void
    public var updateChat: @Sendable (UpdateChatRequest) async throws -> Void
    public var getModels: @Sendable (_ organizationID: String) async throws -> OrganizationChatModelsResponse
    public var uploadFile: @Sendable (_ organizationID: String, _ name: String, _ contentType: String, Data) async throws -> UploadChatFileResponse
    public var uploadWorkspaceFile: @Sendable (_ name: String, _ contentType: String, Data, _ progress: @escaping @Sendable (_ fraction: Double) -> Void) async throws -> UploadChatWorkspaceFileResponse
    public var startWorkspace: @Sendable (_ workspaceID: String, _ templateVersionID: String) async throws -> WorkspaceBuild
    /// A stored plan's text (`getChatFileText`).
    public var fetchFileText: @Sendable (_ fileID: String) async throws -> String
    /// The Return key preference (docs/07 section 3.2).
    public var getPreferences: @Sendable () async throws -> UserPreferenceSettings
    /// The prompt history, newest first (docs/07 section 3.15).
    public var getPrompts: @Sendable () async throws -> ChatPromptsResponse
    /// The "/" menu's skill lists and built-in commands (docs/07 section 3.13).
    public var slash: ComposerSlashService
    /// The plus menu's MCP servers and workspaces (docs/07 sections 3.7, 3.8).
    public var plusMenu: ComposerPlusMenuService
    /// The setup notice above the composer (docs/07 section 3.16).
    public var setup: AgentSetupService
    /// "Refresh context" (`refreshChatContext`, docs/07 section 3.11).
    public var refreshContext: @Sendable () async throws -> Chat
    /// The user's and the organization's compaction thresholds behind the
    /// context popover's "Compacts at" (`ChatPageContent.tsx:429-441`).
    public var getCompactionThresholds: @Sendable () async throws -> UserChatCompactionThresholds
    public var getModelOverrides: @Sendable (_ organizationID: String) async throws -> ChatModelOverridesResponse
    /// The context sheet's threshold slider and its Reset
    /// (`AgentSettingsCompactionPage.tsx:38-45`).
    public var updateCompactionThreshold: @Sendable (_ modelID: String, _ percent: Int) async throws -> Void
    public var deleteCompactionThreshold: @Sendable (_ modelID: String) async throws -> Void
    /// The queue's `canUpdateChat` check (`ChatPageContent.tsx:398-412`).
    /// The default allows, for tests and the harness.
    public var canUpdateChat: @Sendable (AuthorizationRequest) async throws -> Bool

    /// The workspace that the agent asks to use, and the answer to it.
    public var getWorkspaceRequest: @Sendable () async throws -> ChatWorkspaceRequest?
    public var answerWorkspaceRequest: @Sendable (AnswerChatWorkspaceRequest) async throws -> Void

    public init(
        sendMessage: @escaping @Sendable (CreateChatMessageRequest) async throws -> CreateChatMessageResponse?,
        editMessage: @escaping @Sendable (Int64, EditChatMessageRequest) async throws -> Void,
        interrupt: @escaping @Sendable () async throws -> Chat,
        deleteQueued: @escaping @Sendable (Int64) async throws -> Void,
        promoteQueued: @escaping @Sendable (Int64) async throws -> Void,
        editQueued: @escaping @Sendable (Int64, EditChatQueuedMessageRequest) async throws -> Void,
        updateChat: @escaping @Sendable (UpdateChatRequest) async throws -> Void,
        getModels: @escaping @Sendable (String) async throws -> OrganizationChatModelsResponse,
        uploadFile: @escaping @Sendable (String, String, String, Data) async throws -> UploadChatFileResponse,
        uploadWorkspaceFile: @escaping @Sendable (String, String, Data, @escaping @Sendable (Double) -> Void) async throws -> UploadChatWorkspaceFileResponse,
        fetchFileText: @escaping @Sendable (String) async throws -> String,
        getPreferences: @escaping @Sendable () async throws -> UserPreferenceSettings,
        getPrompts: @escaping @Sendable () async throws -> ChatPromptsResponse,
        slash: ComposerSlashService = ComposerSlashService(),
        plusMenu: ComposerPlusMenuService = ComposerPlusMenuService(),
        setup: AgentSetupService = .member,
        refreshContext: @escaping @Sendable () async throws -> Chat = { throw CancellationError() },
        getCompactionThresholds: @escaping @Sendable () async throws -> UserChatCompactionThresholds = { throw CancellationError() },
        getModelOverrides: @escaping @Sendable (String) async throws -> ChatModelOverridesResponse = { _ in throw CancellationError() },
        updateCompactionThreshold: @escaping @Sendable (String, Int) async throws -> Void = { _, _ in throw CancellationError() },
        deleteCompactionThreshold: @escaping @Sendable (String) async throws -> Void = { _ in throw CancellationError() },
        canUpdateChat: @escaping @Sendable (AuthorizationRequest) async throws -> Bool = { _ in true },
        startWorkspace: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw CancellationError() },
        getWorkspaceRequest: @escaping @Sendable () async throws -> ChatWorkspaceRequest? = { nil },
        answerWorkspaceRequest: @escaping @Sendable (AnswerChatWorkspaceRequest) async throws -> Void = { _ in throw CancellationError() }
    ) {
        self.getWorkspaceRequest = getWorkspaceRequest
        self.answerWorkspaceRequest = answerWorkspaceRequest
        self.startWorkspace = startWorkspace
        self.canUpdateChat = canUpdateChat
        self.getCompactionThresholds = getCompactionThresholds
        self.getModelOverrides = getModelOverrides
        self.updateCompactionThreshold = updateCompactionThreshold
        self.deleteCompactionThreshold = deleteCompactionThreshold
        self.setup = setup
        self.refreshContext = refreshContext
        self.slash = slash
        self.plusMenu = plusMenu
        self.fetchFileText = fetchFileText
        self.getPreferences = getPreferences
        self.getPrompts = getPrompts
        self.sendMessage = sendMessage
        self.editMessage = editMessage
        self.interrupt = interrupt
        self.deleteQueued = deleteQueued
        self.promoteQueued = promoteQueued
        self.editQueued = editQueued
        self.updateChat = updateChat
        self.getModels = getModels
        self.uploadFile = uploadFile
        self.uploadWorkspaceFile = uploadWorkspaceFile
    }

    public static func live(client: APIClient, chatID: String) -> ComposerService {
        ComposerService(
            sendMessage: {
                let reply = try await client.send(API.createChatMessage(chatID: chatID, request: $0))
                return try? WireJSON.decoder.decode(CreateChatMessageResponse.self, from: reply)
            },
            editMessage: { _ = try await client.send(API.editChatMessage(chatID: chatID, messageID: $0, request: $1)) },
            interrupt: { try await client.send(API.interruptChat(chatID: chatID)) },
            deleteQueued: { _ = try await client.send(API.deleteChatQueuedMessage(chatID: chatID, queuedMessageID: $0)) },
            promoteQueued: { _ = try await client.send(API.promoteChatQueuedMessage(chatID: chatID, queuedMessageID: $0)) },
            editQueued: { _ = try await client.send(API.editChatQueuedMessage(chatID: chatID, queuedMessageID: $0, request: $1)) },
            updateChat: { _ = try await client.send(API.updateChat(chatID: chatID, request: $0)) },
            getModels: { try await client.send(API.getChatModels(organizationID: $0)) },
            uploadFile: { organizationID, name, type, data in
                try await client.send(API.uploadChatFile(organizationID: organizationID, fileName: name, contentType: type, data: data))
            },
            uploadWorkspaceFile: { name, type, data, progress in
                try await client.send(
                    API.uploadChatWorkspaceFile(chatID: chatID, fileName: name, contentType: type, data: data),
                    onBodySent: uploadPercentReporter(total: data.count, progress)
                )
            },
            fetchFileText: { String(decoding: try await client.send(API.getChatFile(fileID: $0)), as: UTF8.self) },
            getPreferences: { try await client.send(API.getUserPreferenceSettings()) },
            // PROMPT_HISTORY_LIMIT (`queries/chats.ts:1536`).
            getPrompts: { try await client.send(API.getChatPrompts(chatID: chatID, limit: 500)) },
            slash: .live(client: client, chatID: chatID),
            plusMenu: .live(client: client),
            setup: .live(client: client),
            refreshContext: { try await client.send(API.refreshChatContext(chatID: chatID)) },
            getCompactionThresholds: { try await client.send(API.getUserChatCompactionThresholds()) },
            getModelOverrides: { try await client.send(API.getOrganizationChatModelOverrides(organizationID: $0)) },
            updateCompactionThreshold: { modelID, percent in
                _ = try await client.send(API.updateUserChatCompactionThreshold(
                    modelID: modelID,
                    request: UpdateUserChatCompactionThresholdRequest(thresholdPercent: percent)
                ))
            },
            deleteCompactionThreshold: { _ = try await client.send(API.deleteUserChatCompactionThreshold(modelID: $0)) },
            canUpdateChat: { try await client.send(API.checkAuthorization($0))[AuthorizationRequest.updateChatKey] ?? false },
            startWorkspace: { try await client.send(API.startWorkspace(workspaceID: $0, templateVersionID: $1)) },
            getWorkspaceRequest: { try decodeWorkspaceRequest(await client.send(API.getChatWorkspaceRequest(chatID: chatID))) },
            answerWorkspaceRequest: { _ = try await client.send(API.answerChatWorkspaceRequest(chatID: chatID, request: $0)) }
        )
    }
}

/// The lists behind the plus menu's "MCP servers" and "Attach workspace"
/// rows (`AgentChatPage.tsx:201-204`, `ChatPageContent.tsx:423`). Each
/// default fails, which leaves its list unknown.
public struct ComposerPlusMenuService: Sendable {
    public var mcpServers: @Sendable (_ organizationID: String) async throws -> [MCPServerConfig]
    public var workspaces: @Sendable () async throws -> WorkspacesResponse

    public init(
        mcpServers: @escaping @Sendable (String) async throws -> [MCPServerConfig] = { _ in throw CancellationError() },
        workspaces: @escaping @Sendable () async throws -> WorkspacesResponse = { throw CancellationError() }
    ) {
        self.mcpServers = mcpServers
        self.workspaces = workspaces
    }

    public static func live(client: APIClient) -> ComposerPlusMenuService {
        ComposerPlusMenuService(
            mcpServers: { try await client.send(API.getMCPServerConfigs(organizationID: $0)) },
            workspaces: { try await client.send(API.getWorkspaces(q: "owner:me", limit: 0)) }
        )
    }
}

/// The requests behind the "/" menu: the skill lists it offers and the
/// built-in commands it runs (`ChatMessageInput.tsx:883-913`,
/// `submitChatTurn.ts:157-192`). Each default fails, which leaves its list
/// unknown and its command unrun.
public struct ComposerSlashService: Sendable {
    public var userSkills: @Sendable () async throws -> [SkillMetadata]
    public var organizationSkills: @Sendable (_ organizationID: String) async throws -> [SkillMetadata]
    public var skillPreferences: @Sendable (_ organizationID: String) async throws -> OrganizationSkillPreferences
    public var projectSkills: @Sendable (_ organizationID: String, _ projectID: String) async throws -> [SkillMetadata]
    /// The caller's owned and shared projects, which decide whether chatd
    /// loads a project's skills (`chatProject`, `queries/chatProjects.ts:28-33`).
    public var projects: @Sendable () async throws -> [ChatProject]
    public var compact: @Sendable () async throws -> Chat
    public var clear: @Sendable () async throws -> Chat

    public init(
        userSkills: @escaping @Sendable () async throws -> [SkillMetadata] = { throw CancellationError() },
        organizationSkills: @escaping @Sendable (String) async throws -> [SkillMetadata] = { _ in throw CancellationError() },
        skillPreferences: @escaping @Sendable (String) async throws -> OrganizationSkillPreferences = { _ in throw CancellationError() },
        projectSkills: @escaping @Sendable (String, String) async throws -> [SkillMetadata] = { _, _ in throw CancellationError() },
        projects: @escaping @Sendable () async throws -> [ChatProject] = { throw CancellationError() },
        compact: @escaping @Sendable () async throws -> Chat = { throw CancellationError() },
        clear: @escaping @Sendable () async throws -> Chat = { throw CancellationError() }
    ) {
        self.userSkills = userSkills
        self.organizationSkills = organizationSkills
        self.skillPreferences = skillPreferences
        self.projectSkills = projectSkills
        self.projects = projects
        self.compact = compact
        self.clear = clear
    }

    public static func live(client: APIClient, chatID: String) -> ComposerSlashService {
        var service = skills(client: client)
        service.compact = { try await client.send(API.compactChat(chatID: chatID)) }
        service.clear = { try await client.send(API.clearChat(chatID: chatID)) }
        return service
    }

    /// The skill lists alone, for a composer without a chat.
    public static func skills(client: APIClient) -> ComposerSlashService {
        ComposerSlashService(
            userSkills: { try await client.send(API.getUserSkills(user: "me")) },
            organizationSkills: { try await client.send(API.getOrganizationSkills(organizationID: $0)) },
            skillPreferences: { try await client.send(API.getOrganizationSkillPreferences(organizationID: $0)) },
            projectSkills: { try await client.send(API.getChatProjectSkills(organizationID: $0, projectID: $1)) },
            projects: { try await client.send(API.getChatProjects()) }
        )
    }
}

/// Where the compose draft of each chat is kept between visits
/// (`agents.draft-input.{chatId}`, docs/07 section 3.14).
public struct DraftStorage: Sendable {
    public var read: @Sendable (_ key: String) -> String?
    public var write: @Sendable (_ key: String, _ value: String?) -> Void

    public init(read: @escaping @Sendable (String) -> String?, write: @escaping @Sendable (String, String?) -> Void) {
        self.read = read
        self.write = write
    }

    public static let userDefaults = DraftStorage(
        read: { UserDefaults.standard.string(forKey: $0) },
        write: { key, value in
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    )

    public static func inMemory() -> DraftStorage {
        let box = LockedValue<[String: String]>([:])
        return DraftStorage(read: { box.value[$0] }, write: { key, value in box.withLock { $0[key] = value } })
    }
}
