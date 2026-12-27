import CoderAPI
import CoderModels
import DesignKit
import CoderVoice
import Foundation
import Observation
import QueryCache

/// The new chat page (docs/10 screen 09, docs/06 section 8):
/// `AgentCreateForm.tsx` and the create sequence of `AgentCreatePage.tsx`.
@MainActor
@Observable
public final class NewChatModel {
    @ObservationIgnored let service: NewChatService
    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored private let storage: DraftStorage
    @ObservationIgnored private let uploads: BackgroundUploads

    /// The prompt. Writes persist the draft (06 section 8.7).
    public var text: String {
        didSet {
            guard text != oldValue else { return }
            invisibleCharacterCount = PromptText.countInvisibleCharacters(text)
            if let linkPrompt, text != linkPrompt { isLinkPromptEdited = true }
            if !isSubmitting { persistDraft() }
        }
    }
    /// The web's `invisibleCharCount` (`AgentChatInput.tsx:720-741`).
    public private(set) var invisibleCharacterCount = 0
    public private(set) var attachments: [ComposerAttachment] = []
    /// Skill chips from the "/" menu, sent ahead of the text. Writes persist
    /// the draft, as the text's do.
    public internal(set) var chips: [ComposerChip] = [] {
        didSet {
            guard chips != oldValue else { return }
            if linkPrompt != nil { isLinkPromptEdited = true }
            if !isSubmitting { persistDraft() }
        }
    }
    public var isPlanFirst = false
    public var notice: CoderToast?
    public let dictation: DictationModel
    @ObservationIgnored private var dictationSnapshot: String?
    public private(set) var createError: ChatDetailError?
    /// The last created chat's prompt, which the chat shows as its first
    /// row until its messages load (DECISIONS P10).
    public private(set) var createdFirstMessage: CreatedFirstMessage?
    /// From Send until the create fails. A created chat closes the page,
    /// so it stays true after a create.
    public private(set) var isSubmitting = false
    /// An organization change waiting for the user to confirm dropping the
    /// attachments (06 section 8.2).
    public var pendingOrganizationChange: Organization?

    private var selectedOrganizationID: String?
    private var storedWorkspaceID: String?
    private var pickedProject: ChatProject?
    private var pickedModelID: String?
    private var pickedEfforts: [String: String] = [:]
    private var userMCPServerIDs: [String]?

    @ObservationIgnored private var uploadTasks: [UUID: Task<Void, Never>] = [:]
    /// Bytes of files that upload into the workspace once the chat exists
    /// (`AgentCreateForm.tsx:796-806`).
    @ObservationIgnored private var queuedWorkspaceFiles: [UUID: Data] = [:]
    /// Rereads the workspaces while a queued file waits for its workspace.
    @ObservationIgnored private var heldFilesWatch: Task<Void, Never>?
    @ObservationIgnored private let heldFilesInterval: Duration
    /// Starts the selected workspace for the files that wait on it.
    @ObservationIgnored private lazy var workspaceStart = WorkspaceStartModel(
        cache: cache,
        workspace: { [weak self] in self?.selectedWorkspace },
        startBuild: service.startWorkspace
    )

    static let draftKey = "agents.empty-input"
    static let organizationKey = "agents.selected-organization-id"
    static let workspaceKey = "agents.selected-workspace-id"
    static func mcpSelectionKey(_ organizationID: String) -> String { ConversationFeature.mcpSelectionKey(organizationID) }
    static func reasoningEffortKey(_ modelID: String) -> String { "agents.reasoning-effort.\(modelID)" }

    @ObservationIgnored let currentUserID: String?
    /// The model picker's "Recent", newest first.
    public private(set) var recentModelIDs: [String] = []

    /// The project page New chat opened from (docs/06 section 7.10): it
    /// starts selected and can be changed like on All chats, the draft has
    /// its own key, and choices made here are not saved as the user's
    /// defaults.
    public let entryProject: ChatProject?

    /// The failed build "Debug with Coder Agents" opened the page for.
    public let debugBuildID: String?
    /// Nil without a debug build (`AgentCreatePage.tsx:185-273`).
    public private(set) var debugPrefill: DebugBuildPrefill?
    /// The logs file, uploaded once the organization is known
    /// (`AgentCreateForm.tsx:904-929`).
    private var pendingPrefillFile: (name: String, text: String)?
    /// The text a prompt link opened the page with (`AgentCreatePage.tsx:193-197`).
    public let linkPrompt: String?
    /// `isPrefillEdited` (`AgentCreateForm.tsx:349, 1064-1068`).
    private var isLinkPromptEdited = false
    /// False while a prefill fills the page: the stored draft is neither
    /// read nor written (`useEmptyStateDraft`, `AgentCreateForm.tsx:131-150`).
    @ObservationIgnored private var usesStoredDraft: Bool

    /// The "/" menu's state (ComposerModel+SlashMenu.swift).
    var slashTrigger: SlashTrigger?
    var slashMenuSelectedIndex = 0
    @ObservationIgnored var dismissedSlashOffset: Int?
    @ObservationIgnored var skillsObservedSince: Date?
    public internal(set) var caretRequest: ComposerCaretRequest?
    public internal(set) var undoableEdit: ComposerUndoableEdit?
    /// Bumped to ask the prompt to take focus.
    public private(set) var focusRequest = 0
    /// The organization and project the skill chips were picked under.
    @ObservationIgnored private var skillChipScope: (organizationID: String?, projectID: String?)?

    /// `agents.empty-input`, or `agents.empty-input:{projectId}` in a project.
    var draftStorageKey: String { Self.draftStorageKey(entryProject) }

    private static func draftStorageKey(_ project: ChatProject?) -> String {
        project.map { "\(draftKey):\($0.id)" } ?? draftKey
    }

    public let setup: AgentSetupModel

    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isServerUnreachable: @MainActor () -> Bool = { false }
    public var isOffline: Bool { isServerUnreachable() }

    /// The notice above the composer (`AgentCreateForm.tsx:644-655`).
    public var setupNotice: AgentSetupNotice? {
        guard !isOffline else { return nil }
        let catalog = modelCatalog
        return setup.notice(catalog: catalog, modelCount: catalog == nil ? nil : modelOptions.count)
    }

    public init(
        service: NewChatService,
        cache: QueryCache,
        storage: DraftStorage = .userDefaults,
        entryProject: ChatProject? = nil,
        debugBuildID: String? = nil,
        linkPrompt: String? = nil,
        currentUserID: String? = nil,
        dictationEngine: (any DictationEngine)? = nil,
        heldFilesInterval: Duration = .seconds(3),
        uploads: BackgroundUploads? = nil
    ) {
        self.uploads = uploads ?? BackgroundUploads(storage: .inMemory())
        self.service = service
        self.heldFilesInterval = heldFilesInterval
        self.currentUserID = currentUserID
        recentModelIDs = RecentModels.read(storage, userID: currentUserID)
        dictation = DictationModel(engine: dictationEngine)
        setup = AgentSetupModel(service: service.setup, cache: cache)
        self.cache = cache
        self.storage = storage
        self.entryProject = entryProject
        self.debugBuildID = debugBuildID
        // The debug link wins when both are present.
        self.linkPrompt = debugBuildID == nil ? linkPrompt : nil
        debugPrefill = debugBuildID == nil ? nil : .loading
        usesStoredDraft = debugBuildID == nil && self.linkPrompt == nil
        let storedDraft = usesStoredDraft ? storage.read(Self.draftStorageKey(entryProject)) : nil
        let draft = self.linkPrompt.map { EditorContent(text: $0, chips: []) } ?? EditorContent(storedDraft: storedDraft)
        text = draft.text
        invisibleCharacterCount = PromptText.countInvisibleCharacters(draft.text)
        chips = draft.chips
        selectedOrganizationID = entryProject?.organizationID ?? storage.read(Self.organizationKey)
        pickedProject = entryProject
        storedWorkspaceID = storage.read(Self.workspaceKey)
    }

    // MARK: Loading

    /// Loads what the page needs regardless of organization, and keeps the
    /// shared lists observed while the page shows.
    public func load() async {
        let service = service
        cache.observe(QueryDefinition(key: .organizations) { try await service.organizations() })
        cache.observe(QueryDefinition(key: .entitlements) { try await service.entitlements() })
        cache.observe(QueryDefinition(key: .chatProjects) { try await service.projects() })
        cache.observe(QueryDefinition(key: .preferenceSettings, fetch: service.preferences))
        cache.observe(QueryDefinition(key: Self.workspacesKey, fetch: service.workspaces))
        defer {
            cache.release(.organizations)
            cache.release(.entitlements)
            cache.release(.chatProjects)
            cache.release(.preferenceSettings)
            cache.release(Self.workspacesKey)
        }
        // `enabled: showOrganizations` (`AgentCreateForm.tsx:374-381`), known
        // once the organization list and entitlements are.
        await waitUntil { self.organizations != nil && self.cache.areEntitlementsSettled }
        let observesPermissions = !Task.isCancelled && showsOrganizations
        if observesPermissions {
            let check = Self.chatCreateCheck
            cache.observe(QueryDefinition(key: Self.permittedOrganizationsKey) { try await service.permittedOrganizations(check) })
        }
        defer { if observesPermissions { cache.release(Self.permittedOrganizationsKey) } }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    static let chatCreateCheck = AuthorizationCheck(object: AuthorizationObject(resourceType: .chat, ownerID: "me"), action: .create)
    public static let permittedOrganizationsKey = QueryKey.permittedOrganizations(chatCreateCheck)

    /// `permittedOrgsQuery.data`: nil while pending, `[]` when no
    /// organization passes the check (`AgentCreateForm.tsx:390-394`).
    var permittedOrganizationsData: [Organization]? {
        cache.data(Self.permittedOrganizationsKey, as: [Organization].self)
    }

    /// `permittedOrgsQuery.error`, shown even beside cached data
    /// (`AgentCreateForm.tsx:986-988`).
    public var permissionsError: String? {
        guard !isOffline && showsOrganizations else { return nil }
        return queryError(Self.permittedOrganizationsKey)
    }

    /// Loads the effective organization's models, MCP servers and personal
    /// overrides; the view restarts it when the organization changes.
    public func loadOrganization() async {
        guard let organizationID = effectiveOrganization?.id else { return }
        let service = service
        let modelsKey = QueryKey.organizationChatModels(organizationID: organizationID)
        let serversKey = QueryKey.mcpServerConfigs(organizationID: organizationID)
        let overridesKey = QueryKey.userChatPersonalModelOverrides(organizationID: organizationID)
        cache.observe(QueryDefinition(key: modelsKey) { try await service.models(organizationID) })
        cache.observe(QueryDefinition(key: serversKey) { try await service.mcpServers(organizationID) })
        cache.observe(QueryDefinition(key: overridesKey) { try await service.modelOverrides(organizationID) })
        defer {
            cache.release(modelsKey)
            cache.release(serversKey)
            cache.release(overridesKey)
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// The effective organization's personal overrides
    /// (`AgentCreateForm.tsx:520-522`), shared with Settings.
    private var overrides: UserChatPersonalModelOverridesResponse? {
        guard let organizationID = effectiveOrganization?.id else { return nil }
        return cache.data(.userChatPersonalModelOverrides(organizationID: organizationID), as: UserChatPersonalModelOverridesResponse.self)
    }

    /// `personalModelOverridesQuery.error`, shown even beside cached data
    /// (`AgentCreateForm.tsx:990-991`).
    public var overridesError: String? {
        guard let organizationID = effectiveOrganization?.id else { return nil }
        return queryError(.userChatPersonalModelOverrides(organizationID: organizationID))
    }

    /// `mcpServersQuery.error`, shown only while there is no list
    /// (`AgentCreateForm.tsx:982-984`).
    public var mcpServersError: String? {
        guard let organizationID = effectiveOrganization?.id, mcpServers == nil else { return nil }
        return queryError(.mcpServerConfigs(organizationID: organizationID))
    }

    private func queryError(_ key: QueryKey) -> String? {
        let state = cache.state(key)
        guard state.status == .error, let error = state.error else { return nil }
        return errorMessage(error, fallback: L10n.string("composer.error.unexpected"))
    }

    // MARK: Organization (06 section 8.2)

    public var organizations: [Organization]? { cache.data(.organizations, as: [Organization].self) }

    /// `showOrganizations` (`DashboardProvider.tsx:72-76`).
    var showsOrganizations: Bool {
        (organizations?.count ?? 0) > 1 || cache.isFeatureVisible(.multipleOrganizations)
    }

    public var permittedOrganizations: [Organization] {
        guard let organizations else { return [] }
        // The dashboard list is authoritative when the selector is hidden,
        // even beside a cached entry (`AgentCreateForm.tsx:382-387`).
        guard showsOrganizations else { return organizations }
        return permittedOrganizationsData ?? []
    }

    /// `orgSelectionSettled`.
    public var isOrganizationSettled: Bool {
        organizations != nil && cache.areEntitlementsSettled && (!showsOrganizations || permittedOrganizationsData != nil)
    }

    /// The user may not create chats here.
    public var isDenied: Bool { denial != nil }

    /// `denial` (`AgentCreateForm.tsx:255-260`): no permitted organization
    /// first, then an entry project whose organization is not permitted
    /// while it stays selected.
    public var denial: NewChatDenial? {
        guard isOrganizationSettled else { return nil }
        if permittedOrganizations.isEmpty { return .product }
        guard let project = selectedEntryProject, effectiveOrganization == nil else { return nil }
        // Named from the full list (`AgentCreateForm.tsx:945-947`).
        let organization = organizations?.first { $0.id == project.organizationID }
        return .lockedOrganization(name: organization.map { $0.displayName.isEmpty ? $0.name : $0.displayName })
    }

    public private(set) var isRefreshingAccess = false

    /// The alert's Refresh: the web reloads the page; here only the queries
    /// the denial reads refetch.
    public func refreshAccess() async {
        guard !isRefreshingAccess else { return }
        isRefreshingAccess = true
        defer { isRefreshingAccess = false }
        async let organizations: Void = cache.refetch(.organizations)
        async let permitted: Void = cache.refetch(Self.permittedOrganizationsKey)
        _ = await (organizations, permitted)
    }

    /// `resolveOrganization` (`AgentCreateForm.tsx:245-253`).
    public var effectiveOrganization: Organization? {
        let permitted = permittedOrganizations
        if let project = selectedEntryProject {
            // No fallback to another organization (`AgentCreateForm.tsx:245-260`).
            return permitted.first { $0.id == project.organizationID }
        }
        if let selectedOrganizationID, let selected = permitted.first(where: { $0.id == selectedOrganizationID }) {
            return selected
        }
        return permitted.first(where: \.isDefault) ?? permitted.first
    }

    public var showsOrganizationPicker: Bool {
        isOrganizationSettled && effectiveOrganization != nil
    }

    /// Asks first when attachments would be dropped (`AgentCreateForm.tsx:1006-1016`).
    public func requestOrganization(_ organization: Organization) {
        guard organization.id != effectiveOrganization?.id else { return }
        if !attachments.isEmpty {
            pendingOrganizationChange = organization
            return
        }
        selectOrganization(organization)
    }

    public func confirmOrganizationChange() {
        guard let organization = pendingOrganizationChange else { return }
        pendingOrganizationChange = nil
        for id in attachments.map(\.id) { removeAttachment(id) }
        selectOrganization(organization)
    }

    private func selectOrganization(_ organization: Organization) {
        selectedOrganizationID = organization.id
        storedWorkspaceID = nil
        if entryProject == nil {
            storage.write(Self.organizationKey, organization.id)
            storage.write(Self.workspaceKey, nil)
        }
        userMCPServerIDs = nil
        pickedProject = nil
    }

    // MARK: Project (06 section 8.3)

    var projectsState: QueryState { cache.state(.chatProjects) }

    public var isProjectsLoading: Bool { cache.data(.chatProjects, as: [ChatProject].self) == nil && projectsState.error == nil }

    public var projectsError: String? {
        guard cache.data(.chatProjects, as: [ChatProject].self) == nil, let error = projectsState.error else { return nil }
        return errorMessage(error, fallback: L10n.string("newChat.project.loadFailed"))
    }

    /// The effective organization's projects; the server rejects others.
    public var projectOptions: [ChatProject] {
        let organizationID = effectiveOrganization?.id ?? ""
        return (cache.data(.chatProjects, as: [ChatProject].self) ?? []).filter { $0.organizationID == organizationID }
    }

    /// Stays open on an entry project's denial so another choice can lift it.
    public var showsProjectPicker: Bool { isOrganizationSettled && denial != .product }

    /// The entry project while it is still the pick.
    private var selectedEntryProject: ChatProject? {
        guard let entryProject, pickedProject?.id == entryProject.id else { return nil }
        return entryProject
    }

    /// A loaded list is authoritative: it drops a deleted project. The entry
    /// project shows while its organization is unresolved or denied.
    public var selectedProject: ChatProject? {
        if let project = selectedEntryProject, effectiveOrganization == nil { return project }
        guard let pickedProject, pickedProject.organizationID == effectiveOrganization?.id else { return nil }
        guard cache.data(.chatProjects, as: [ChatProject].self) != nil else { return pickedProject }
        return projectOptions.first { $0.id == pickedProject.id }
    }

    public func selectProject(_ project: ChatProject?) { pickedProject = project }

    public func retryProjects() async { await cache.refetch(.chatProjects) }

    // MARK: Workspace (06 section 8.4)

    /// `workspaces({ q: "owner:me", limit: 0 })` (`AgentCreatePage.tsx:137`),
    /// the entry the conversation's plus menu reads too.
    static let workspacesKey = QueryKey.workspacesAll(q: "owner:me")

    /// A chat cannot use a workspace whose template the user cannot see.
    public var workspaces: [Workspace]? {
        cache.data(Self.workspacesKey, as: WorkspacesResponse.self)?.workspaces.filter(\.isTemplateAvailable)
    }

    /// `workspacesQuery.error` (`AgentCreateForm.tsx:981`), kept beside the
    /// cached list when a refetch fails.
    public var workspacesError: String? {
        let state = cache.state(Self.workspacesKey)
        guard state.status == .error, let error = state.error else { return nil }
        return errorMessage(error, fallback: L10n.string("composer.error.unexpected"))
    }

    /// `workspacesQuery.isLoading`: no data yet and no failed load. It holds
    /// before `load()` starts too, as the web's query fetches from its first
    /// render.
    public var isWorkspacesLoading: Bool { workspaces == nil && cache.state(Self.workspacesKey).status == .pending }

    /// The user's workspaces, limited to the effective organization when
    /// organizations show.
    public var workspaceOptions: [Workspace] {
        let all = workspaces ?? []
        guard showsOrganizations else { return all }
        guard let organizationID = effectiveOrganization?.id else { return [] }
        return all.filter { $0.organizationID == organizationID }
    }

    /// Every workspace the picker lists, with the ones from another
    /// organization disabled unless selected.
    public var pickerWorkspaces: [Workspace] { workspaces ?? [] }

    public func isWorkspaceSelectable(_ workspace: Workspace) -> Bool {
        workspace.id == selectedWorkspaceID || !showsOrganizations || workspace.organizationID == effectiveOrganization?.id
    }

    /// The organization a workspace created for the draft must be in; nil when
    /// the deployment shows no organizations.
    var newWorkspaceOrganizationID: String? { showsOrganizations ? effectiveOrganization?.id : nil }

    /// `effectiveWorkspaceId`: a stored id outside the list is ignored for
    /// now, not deleted.
    public var selectedWorkspaceID: String? {
        guard let storedWorkspaceID else { return nil }
        if isWorkspacesLoading || workspaceOptions.contains(where: { $0.id == storedWorkspaceID }) { return storedWorkspaceID }
        return nil
    }

    public var selectedWorkspace: Workspace? { workspaceOptions.first { $0.id == selectedWorkspaceID } }

    var isWorkspaceValidationPending: Bool { storedWorkspaceID != nil && isWorkspacesLoading }

    /// Choosing the selected workspace again clears it.
    public func toggleWorkspace(_ workspace: Workspace) {
        let next: String? = workspace.id == selectedWorkspaceID ? nil : workspace.id
        storedWorkspaceID = next
        if entryProject == nil { storage.write(Self.workspaceKey, next) }
        dropQueuedWorkspaceFilesIfNeeded()
    }

    /// A workspace just created from the picker. The list is read again
    /// first, as a workspace it lacks does not count as selected.
    func attachCreatedWorkspace(_ workspace: Workspace) async {
        await cache.refetch(Self.workspacesKey)
        guard workspace.id != selectedWorkspaceID, isWorkspaceSelectable(workspace) else { return }
        toggleWorkspace(workspace)
    }

    /// `canUploadWorkspaceFiles`: the workspace has a connected root agent.
    var canUploadWorkspaceFiles: Bool {
        guard let selectedWorkspace else { return false }
        return selectedWorkspace.latestBuild.resources.flatMap { $0.agents ?? [] }.contains { $0.parentID == nil && $0.status == .connected }
    }

    // MARK: Models (06 section 8.5)

    var modelCatalog: OrganizationChatModelsResponse? {
        effectiveOrganization.flatMap { cache.data(.organizationChatModels(organizationID: $0.id), as: OrganizationChatModelsResponse.self) }
    }

    /// `catalog.isLoading` (`utils/modelOptions.ts:323`): no organization
    /// disables the query (`queries/chats.ts:2922`), so a denied form shows
    /// "Select model" rather than loading.
    public var isModelCatalogLoading: Bool {
        guard let organizationID = effectiveOrganization?.id else { return false }
        return modelCatalog == nil && cache.state(.organizationChatModels(organizationID: organizationID)).error == nil
    }

    public var modelsError: String? {
        guard !isOffline, let organizationID = effectiveOrganization?.id,
              let error = cache.state(.organizationChatModels(organizationID: organizationID)).error else { return nil }
        return errorMessage(error, fallback: L10n.string("composer.error.unexpected"))
    }

    public var modelOptions: [ModelSelectorOption] {
        guard let organizationID = effectiveOrganization?.id else { return [] }
        return CoderModels.modelOptions(from: modelCatalog, organizationID: organizationID)
    }

    /// `getModelSelectorHelp` (`AgentCreateForm.tsx:638-643`).
    public var showsAPIKeysHelp: Bool {
        !isOffline && showsModelSelectorHelp(isLoading: !isOrganizationSettled || isModelCatalogLoading, options: modelOptions, catalog: modelCatalog)
    }

    public var modelPlaceholder: ModelSelectorPlaceholder {
        if isDenied { return .selectModel }
        return modelSelectorPlaceholder(
            options: modelOptions,
            isLoading: !isOrganizationSettled || isModelCatalogLoading,
            hasConfiguredModels: hasConfiguredModelsInCatalog(modelCatalog),
            catalog: modelCatalog
        )
    }

    /// The root personal override when the overrides are enabled.
    private var rootOverride: ChatPersonalModelOverride? {
        guard let overrides, overrides.enabled, overrides.root.isSet else { return nil }
        return overrides.root
    }

    private var rootOverrideModelID: String {
        guard let rootOverride, rootOverride.mode == .model,
              modelOptions.contains(where: { $0.id == rootOverride.modelConfigID }) else { return "" }
        return rootOverride.modelConfigID
    }

    private var defaultModelID: String {
        usableDefaultModelID(models: modelCatalog?.models ?? [], options: modelOptions, organizationID: effectiveOrganization?.id ?? "")
    }

    private var validPickedModelID: String? {
        guard let pickedModelID, modelOptions.contains(where: { $0.id == pickedModelID }) else { return nil }
        return pickedModelID
    }

    /// The displayed model (`AgentCreateForm.tsx:546-583`).
    public var selectedModelID: String {
        if let validPickedModelID { return validPickedModelID }
        let fallback = defaultModelID.isEmpty ? (modelOptions.first?.id ?? "") : defaultModelID
        let rootDisplay = rootOverride?.mode == .chatDefault ? fallback : rootOverrideModelID
        return rootDisplay.isEmpty ? fallback : rootDisplay
    }

    public var selectedModel: ModelSelectorOption? {
        let id = selectedModelID
        return modelOptions.first { $0.id == id }
    }

    /// The `model_config_id` sent (`AgentCreateForm.tsx:584-592`).
    var submittedModelID: String? {
        if let validPickedModelID { return validPickedModelID }
        if !rootOverrideModelID.isEmpty { return rootOverrideModelID }
        return nonEmpty(selectedModelID)
    }

    /// `effectiveReasoningEffort` (`AgentCreateForm.tsx:599-619`).
    public var reasoningEffort: String? {
        guard let option = selectedModel else { return nil }
        let efforts = option.reasoningEfforts ?? []
        let stored = storage.read(Self.reasoningEffortKey(option.id))
        let rootEffort = option.id == rootOverrideModelID ? rootOverride?.reasoningEffort : nil
        return pickReasoningEffort(pickedEfforts[option.id] ?? stored ?? rootEffort, efforts: efforts, defaultValue: option.reasoningEffortDefault)
    }

    public func selectModel(_ id: String) { pickedModelID = id }

    public func selectReasoningEffort(_ effort: String) {
        let modelID = selectedModelID
        pickedEfforts[modelID] = effort
        storage.write(Self.reasoningEffortKey(modelID), effort)
    }

    // MARK: MCP servers (06 section 8.6, 07 section 3.8)

    /// The organization's enabled servers, nil until they load. The
    /// conversation and Settings share the entry (`AgentCreateForm.tsx:425-429`).
    public var mcpServers: [MCPServerConfig]? {
        guard let organizationID = effectiveOrganization?.id else { return nil }
        return cache.data(.mcpServerConfigs(organizationID: organizationID), as: [MCPServerConfig].self)?.filter(\.enabled)
    }

    var isMCPSelectionUnresolved: Bool { effectiveOrganization != nil && mcpServers == nil }

    /// `effectiveMCPServerIds`: this visit's choice, the saved selection,
    /// then the defaults.
    public var mcpServerIDs: [String] {
        if let userMCPServerIDs { return userMCPServerIDs }
        let servers = mcpServers ?? []
        if let organizationID = effectiveOrganization?.id, let saved = savedMCPSelection(organizationID, servers: servers) {
            return saved
        }
        return servers.filter { $0.availability == "force_on" || $0.availability == "default_on" }.map(\.id)
    }

    /// `getSavedMCPSelection` (`mcpSelection.ts:39-91`) without the legacy key,
    /// which only the web ever wrote.
    private func savedMCPSelection(_ organizationID: String, servers: [MCPServerConfig]) -> [String]? {
        guard let raw = storage.read(Self.mcpSelectionKey(organizationID)), !servers.isEmpty,
              let parsed = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) else { return nil }
        let enabled = Set(servers.map(\.id))
        var restored = parsed.filter { enabled.contains($0) }
        for server in servers where server.availability == "force_on" && !restored.contains(server.id) {
            restored.append(server.id)
        }
        return restored
    }

    public func setMCPServer(_ id: String, enabled: Bool) {
        let ids = toggledMCPSelection(mcpServerIDs, serverID: id, enabled: enabled)
        userMCPServerIDs = ids
        if entryProject == nil, let organizationID = effectiveOrganization?.id {
            saveMCPSelection(ids, organizationID: organizationID, storage: storage)
        }
    }

    public var mcpMenuRows: [MCPMenuRow] { ConversationFeature.mcpMenuRows(servers: mcpServers ?? [], selectedIDs: mcpServerIDs) }

    public var disconnectedMCPServerCount: Int { (mcpServers ?? []).filter(mcpServerNeedsSignIn).count }

    // MARK: Attachments

    public var imageBudgetBytes: Int { imageBudgetForProvider(selectedModel?.provider) }

    public var hasActiveUploads: Bool { attachments.contains { $0.isInProgress } }
    /// A file drag is over the composer.
    public var isFileDropTargeted = false

    /// Whether `attach` takes a file: none while a send starts, and a chat
    /// file only with an organization.
    func acceptsAttachment(mediaType: String) -> Bool {
        !isSubmitting && (!isChatAttachmentMediaType(mediaType) || effectiveOrganization != nil)
    }

    /// `handleAttach` on this page: chat files upload now; workspace files
    /// wait for the chat (`AgentCreateForm.tsx:748-755`).
    public func attach(
        name rawName: String,
        mediaType: String,
        size: Int,
        previewData: Data? = nil,
        textContent: String? = nil,
        replacing placeholderID: UUID? = nil,
        load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes
    ) {
        if isSubmitting {
            notice = CoderToast(style: .error, text: L10n.string("composer.attachment.waitForSend"))
            return
        }
        let name = sanitizeChatFileName(rawName)
        guard isChatAttachmentMediaType(mediaType) else {
            queueWorkspaceFile(name: name, mediaType: mediaType, size: size, load: load)
            return
        }
        guard let organizationID = effectiveOrganization?.id else { return }
        var plan = planAttachmentUpload(name: name, mediaType: mediaType, size: size, previewData: previewData, route: .chatFile, budget: imageBudgetBytes)
        plan.attachment.textContent = textContent
        if let placeholderID {
            guard let index = attachments.firstIndex(where: { $0.id == placeholderID }) else { return }
            attachments[index] = plan.attachment
        } else {
            attachments.append(plan.attachment)
        }
        guard !plan.attachment.isFailed else { return }
        let id = plan.attachment.id
        let service = service
        let uploads = uploads
        let draftStorageKey = draftStorageKey
        let providerLabel = selectedModel.map { $0.providerLabel ?? $0.provider }
        uploadTasks[id] = Task {
            defer { self.uploadTasks[id] = nil }
            await runAttachmentUpload(plan, providerLabel: providerLabel, load: load, upload: { name, mediaType, data in
                let response = try await uploads.run(name: name, bytes: data.count, scope: draftStorageKey) { _ in
                    try await service.uploadFile(organizationID, name, mediaType, data)
                }
                return .chatFile(fileID: response.id)
            }, update: { self.updateAttachment(id, $0) })
        }
    }

    /// An image still read or converted off the main thread: its chip
    /// shows at once, in the order picked, and processes, which holds a
    /// send back, until `prepare` returns. Nil from `prepare` drops it.
    public func attach(name: String, mediaType: String, preparing prepare: @escaping @Sendable () async -> PreparedAttachment?) {
        if isSubmitting {
            notice = CoderToast(style: .error, text: L10n.string("composer.attachment.waitForSend"))
            return
        }
        guard isChatAttachmentMediaType(mediaType) else {
            // A workspace file shows no thumbnail here; its bytes load when
            // it is queued.
            queueWorkspaceFile(name: sanitizeChatFileName(name), mediaType: mediaType, size: 0) { _ in
                guard let prepared = await prepare() else { throw CancellationError() }
                return AttachmentBytes(data: prepared.data)
            }
            return
        }
        guard effectiveOrganization != nil else { return }
        let placeholder = preparingAttachment(name: name, mediaType: mediaType, route: .chatFile)
        attachments.append(placeholder)
        let id = placeholder.id
        uploadTasks[id] = Task {
            let prepared = await prepare()
            guard !Task.isCancelled else { return }
            self.uploadTasks[id] = nil
            if let prepared {
                attach(name: name, mediaType: mediaType, size: prepared.data.count, previewData: prepared.previewData, replacing: id, load: prepared.load)
            }
            // Gone if the file took its place.
            removeAttachment(id)
        }
    }

    /// With `keepsWithoutWorkspace` the file stays, as failed, until the
    /// user picks a workspace; without it the file is refused.
    func queueWorkspaceFile(
        name: String,
        mediaType: String,
        size: Int,
        keepsWithoutWorkspace: Bool = false,
        load: @escaping @Sendable (Int?) async throws -> AttachmentBytes
    ) {
        if !canUploadWorkspaceFiles, !canHoldWorkspaceFiles {
            notice = CoderToast(style: .error, text: L10n.string("newChat.workspaceFile.unavailable"))
            guard keepsWithoutWorkspace else { return }
        }
        let attachment = ComposerAttachment(name: name, mediaType: mediaType, size: Int64(size), route: .workspace, status: .processing)
        attachments.append(attachment)
        let id = attachment.id
        uploadTasks[id] = Task {
            defer { self.uploadTasks[id] = nil }
            do {
                let bytes = try await load(nil)
                if Task.isCancelled { return }
                self.queuedWorkspaceFiles[id] = bytes.data
                self.updateAttachment(id) {
                    $0.size = Int64(bytes.data.count)
                    $0.status = self.canUploadWorkspaceFiles || self.canHoldWorkspaceFiles
                        ? .uploaded : .failed(L10n.string("newChat.workspaceFile.unavailable"))
                }
                self.settleQueuedWorkspaceFiles()
            } catch {
                self.updateAttachment(id) { $0.status = .failed(attachmentUploadError(error)) }
            }
        }
    }

    /// Queues a workspace file for the next send after its upload failed.
    public func retryAttachment(_ id: UUID) {
        guard !isSubmitting, queuedWorkspaceFiles[id] != nil else { return }
        updateAttachment(id) { $0.status = .uploaded }
        settleQueuedWorkspaceFiles()
    }

    public func canRetryAttachment(_ attachment: ComposerAttachment) -> Bool {
        !isOffline && attachment.failure != nil && queuedWorkspaceFiles[attachment.id] != nil
    }

    // MARK: Files that wait for their workspace

    /// The selected workspace is stopped or starting, so files can wait.
    private var canHoldWorkspaceFiles: Bool { selectedWorkspace != nil && workspaceStart.readiness != .ready }

    public func startWorkspace() {
        guard !isSubmitting, let start = workspaceStart.start() else { return }
        settleQueuedWorkspaceFiles()
        Task {
            await start.value
            settleQueuedWorkspaceFiles()
        }
    }

    /// Holds queued files back while the workspace cannot take them, and
    /// queues them once it can.
    private func settleQueuedWorkspaceFiles() {
        guard !isSubmitting else { return }
        let readiness = workspaceStart.readiness
        for attachment in attachments where queuedWorkspaceFiles[attachment.id] != nil && attachment.failure == nil {
            updateAttachment(attachment.id) {
                if readiness != .ready {
                    $0.hold(readiness)
                } else if canUploadWorkspaceFiles {
                    $0.status = .uploaded
                } else if !$0.isUploaded {
                    $0.status = .failed(L10n.string("newChat.workspaceFile.unavailable"))
                }
            }
        }
        guard heldFilesWatch == nil, hasHeldFiles else { return }
        heldFilesWatch = Task { [weak self, cache, heldFilesInterval] in
            while self?.hasHeldFiles == true {
                do { try await Task.sleep(for: heldFilesInterval) } catch { break }
                await cache.refetch(Self.workspacesKey)
                self?.settleQueuedWorkspaceFiles()
            }
            self?.heldFilesWatch = nil
        }
    }

    private var hasHeldFiles: Bool {
        attachments.contains { $0.needsWorkspaceStart || $0.status == .waitingForWorkspace }
    }

    public func removeAttachment(_ id: UUID) {
        uploadTasks[id]?.cancel()
        uploadTasks[id] = nil
        queuedWorkspaceFiles[id] = nil
        attachments.removeAll { $0.id == id }
    }

    private func updateAttachment(_ id: UUID, _ update: (inout ComposerAttachment) -> Void) {
        if let index = attachments.firstIndex(where: { $0.id == id }) { update(&attachments[index]) }
    }

    /// A workspace change drops files that can no longer go into it
    /// (`AgentCreateForm.tsx:812-834`).
    private func dropQueuedWorkspaceFilesIfNeeded() {
        let queued = attachments.filter { $0.route == .workspace }
        guard !queued.isEmpty else { return }
        guard !canUploadWorkspaceFiles, !canHoldWorkspaceFiles else {
            // One that failed, or came without a workspace, goes to this one.
            for file in queued where canRetryAttachment(file) { updateAttachment(file.id) { $0.status = .uploaded } }
            settleQueuedWorkspaceFiles()
            return
        }
        for attachment in queued { removeAttachment(attachment.id) }
        notice = CoderToast(
            style: .warning,
            text: L10n.format(queued.count == 1 ? "newChat.workspaceFile.removed.one" : "newChat.workspaceFile.removed.other", queued.count)
        )
    }

    // MARK: Debug prefill

    /// Loads the build, then its log only once it is known to have failed,
    /// and fills the page with the prompt and the log file. A failure or a
    /// build that did not fail leaves the plain page with the stored draft.
    public func loadDebugPrefill() async {
        guard let debugBuildID, debugPrefill == .loading else { return }
        let service = service
        let build: WorkspaceBuild
        let logs: [ProvisionerJobLog]
        do {
            build = try await service.workspaceBuild(debugBuildID)
            guard build.job.status == .failed else {
                adoptStoredDraft(.notFailed(build))
                return
            }
            logs = try await service.workspaceBuildLogs(debugBuildID)
        } catch {
            // Leaving the page cancels the loads; the page is gone then.
            guard !Task.isCancelled else { return }
            adoptStoredDraft(.loadFailed(errorMessage(error, fallback: L10n.string("newChat.debugBuild.loadFailed.fallback"))))
            return
        }
        guard !Task.isCancelled else { return }
        text = WorkspaceBuildDebug.prompt(build)
        chips = []
        pendingPrefillFile = (WorkspaceBuildDebug.logsFileName(build), WorkspaceBuildDebug.formatLogs(build, logs))
        debugPrefill = .ready
        focusRequest += 1
        // Attached once: an organization change after this drops the file
        // with the other attachments, and it does not come back.
        await waitUntil { self.canAttachPrefillFile }
        guard let file = pendingPrefillFile, canAttachPrefillFile else { return }
        pendingPrefillFile = nil
        let data = Data(file.text.utf8)
        attach(name: file.name, mediaType: "text/plain", size: data.count) { _ in AttachmentBytes(data: data) }
    }

    /// `organizationAdopted && !isForbidden` (`AgentCreateForm.tsx:918`).
    private var canAttachPrefillFile: Bool {
        isOrganizationSettled && !isDenied && effectiveOrganization != nil
    }

    /// The caution shown with a prompt link's text until the user changes
    /// it (`AgentCreatePage.tsx:258-266`).
    public var linkPromptWarning: String? {
        linkPrompt != nil && !isLinkPromptEdited ? L10n.string("newChat.promptLink.warning") : nil
    }

    private func adoptStoredDraft(_ outcome: DebugBuildPrefill) {
        let draft = EditorContent(storedDraft: storage.read(draftStorageKey))
        text = draft.text
        chips = draft.chips
        usesStoredDraft = true
        showInterruptedUploads()
        debugPrefill = outcome
        focusRequest += 1
    }

    // MARK: Send rules (06 section 8.7)

    /// `isDisabled` of the composer (`AgentCreateForm.tsx:1047-1058`).
    public var isInputDisabled: Bool {
        isOffline || isSubmitting || isDenied || !isOrganizationSettled || isWorkspaceValidationPending
            || isOverridesUnresolved || isMCPSelectionUnresolved || modelOptions.isEmpty
            || setup.isAIGatewayDisabled
    }

    /// The text stays a draft that can be typed offline, though nothing can be sent.
    public var isTextDisabled: Bool { !isOffline && isInputDisabled && !isSubmitting }

    var isOverridesUnresolved: Bool {
        effectiveOrganization != nil && overrides == nil
    }

    public var canSend: Bool {
        !isInputDisabled && !hasActiveUploads
            && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chips.isEmpty
                || attachments.contains(where: \.isUploaded))
    }

    // MARK: Voice input (docs/07 section 3.10)

    public func startDictation() {
        let snapshot = text
        dictationSnapshot = snapshot
        dictation.start { [weak self] transcript in
            guard let self, dictation.isRecording else { return }
            text = appendingDictation(transcript, to: snapshot)
        }
    }

    public func acceptDictation() {
        dictation.stop()
        dictationSnapshot = nil
    }

    public func cancelDictation() {
        dictation.cancel()
        if let dictationSnapshot { text = dictationSnapshot }
        dictationSnapshot = nil
    }

    // MARK: Hardware keyboard

    /// `agent_chat_send_shortcut`, `modifier_enter` until it loads.
    public var sendShortcut: AgentChatSendShortcut {
        effectiveSendShortcut(
            stored: cache.data(.preferenceSettings, as: UserPreferenceSettings.self)?.agentChatSendShortcut,
            isLoading: cache.state(.preferenceSettings).status == .pending
        )
    }

    /// A hardware Return while the "/" menu is closed (`EnterKeyPlugin`,
    /// `ChatMessageInput.tsx:374-424`). The page never streams, so there is
    /// no send after turn. False leaves the key to the text view, which
    /// inserts the line break.
    public func handleReturnKey(_ modifiers: ComposerKeyModifiers, onCreated: @escaping (Chat) -> Void) -> Bool {
        guard ComposerKeyAction.resolve(.returnKey, modifiers, in: ComposerKeyContext(sendShortcut: sendShortcut)) == .send else {
            return false
        }
        submit(onCreated: onCreated)
        return true
    }

    /// The Send button and the send key. A press while a create runs does
    /// nothing, since `send` sets `isSubmitting` before it suspends.
    public func submit(onCreated: @escaping (Chat) -> Void) {
        Task {
            if let chat = await send() { onCreated(chat) }
        }
    }

    // MARK: Create (06 section 8.8)

    /// Says which files were uploading when the app closed, and brings back
    /// the prompt that waited for them. The draft keeps no files, so they
    /// have to be added again. A page opened for a link or a failed build has
    /// its own prompt and leaves this to the next one.
    func showInterruptedUploads() {
        guard usesStoredDraft, let interrupted = uploads.takeInterrupted(scope: draftStorageKey) else { return }
        showNotice(interrupted.notice, style: .warning)
        guard let prompt = interrupted.prompt else { return }
        let draft = restoredDraft(failed: EditorContent(storedDraft: prompt), typed: EditorContent(text: text, chips: chips))
        text = draft.text
        chips = draft.chips
    }

    /// Uploading can take long enough for the app to be closed, so the prompt
    /// is stored with the files until it is sent. It is not the draft, as
    /// another New chat page must not show it meanwhile.
    private func holdUploads(of files: [ComposerAttachment]) -> @MainActor () -> Void {
        uploads.hold(
            files.map { ($0.name, Int($0.size)) }, scope: draftStorageKey,
            prompt: EditorContent(text: text, chips: chips).storedDraft
        )
    }

    /// Creates the chat and returns it, or nil when the page stays.
    public func send() async -> Chat? {
        if dictation.isRecording { acceptDictation() }
        guard canSend, let organizationID = effectiveOrganization?.id else { return nil }
        let workspaceFiles = attachments.filter { $0.route == .workspace && $0.isUploaded }
        if !workspaceFiles.isEmpty, !canUploadWorkspaceFiles {
            if canHoldWorkspaceFiles {
                settleQueuedWorkspaceFiles()
                return nil
            }
            notice = CoderToast(style: .error, text: L10n.string("newChat.workspaceFile.unavailable"))
            return nil
        }
        let failed = attachments.filter { $0.route == .chatFile && $0.isFailed }.count
        if failed > 0 {
            notice = CoderToast(
                style: .warning,
                text: L10n.format(failed == 1 ? "composer.attachmentsSkipped.one" : "composer.attachmentsSkipped.other", failed)
            )
        }
        let skipped = attachments.filter { $0.route == .workspace && $0.isFailed }.count
        if skipped > 0 {
            notice = CoderToast(
                style: .warning,
                text: L10n.format(skipped == 1 ? "composer.workspaceFilesSkipped.one" : "composer.workspaceFilesSkipped.other", skipped)
            )
        }
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let chatFiles = attachments.filter { $0.route == .chatFile && $0.isUploaded }
        var content = buildChatInputContent(ComposerTurn(message: message, chips: chips, attachments: chatFiles))
        let mcpServerIDs = self.mcpServerIDs
        let request = CreateChatRequest(
            organizationID: organizationID,
            content: workspaceFiles.isEmpty ? content : [],
            workspaceID: selectedWorkspaceID,
            projectID: selectedProject?.id,
            modelConfigID: submittedModelID,
            reasoningEffort: reasoningEffort,
            mcpServerIDs: mcpServerIDs.isEmpty ? nil : mcpServerIDs,
            planMode: isPlanFirst ? .plan : nil,
            clientType: .ui
        )
        isSubmitting = true
        createError = nil
        if usesStoredDraft { storage.write(draftStorageKey, nil) }
        // The message goes out after the last upload, also in the background.
        let endHold = workspaceFiles.isEmpty ? nil : holdUploads(of: workspaceFiles)
        defer { endHold?() }
        var created = false
        defer { if !created { isSubmitting = false } }
        let chat: Chat
        do {
            chat = try await service.createChat(request)
        } catch {
            // The request may have invoked a project skill removed
            // elsewhere (`AgentCreatePage.tsx:275-287`).
            if let projectID = request.projectID { cache.invalidate(.key(.chatProjectSkills(projectID: projectID))) }
            createError = chatDetailError(error)
            persistDraft()
            return nil
        }
        if !workspaceFiles.isEmpty {
            guard let references = await uploadWorkspaceFiles(workspaceFiles, chatID: chat.id) else {
                persistDraft()
                return nil
            }
            content += references
            let firstMessage = CreateChatMessageRequest(
                content: content,
                modelConfigID: request.modelConfigID,
                mcpServerIDs: request.mcpServerIDs,
                planMode: isPlanFirst ? "plan" : nil,
                reasoningEffort: request.reasoningEffort
            )
            do {
                try await service.sendMessage(chat.id, firstMessage)
            } catch {
                // A 409 on the archive means the message landed after all.
                if await archiveAfterFailedSend(chat.id) == false {
                    notice = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string("newChat.error.sendFailed")))
                    persistDraft()
                    return nil
                }
            }
        }
        if let modelID = request.modelConfigID {
            RecentModels.record(modelID, in: storage, userID: currentUserID)
            recentModelIDs = RecentModels.read(storage, userID: currentUserID)
        }
        cache.invalidateChatListQueries()
        cache.invalidate(.chatsByWorkspace)
        cache.invalidate(.chatSearches)
        // The web refetches the chat it opens; the create response is the
        // same record, so the top bar shows at once (DECISIONS P10).
        cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let mediaTypes = Dictionary(
            chatFiles.compactMap { attachment in attachment.fileID.map { ($0, attachment.mediaType) } },
            uniquingKeysWith: { first, _ in first }
        )
        createdFirstMessage = CreatedFirstMessage(
            chatID: chat.id,
            content: buildPendingContent(content, original: nil, mediaTypes: mediaTypes),
            modelConfigID: request.modelConfigID
        )
        // The page keeps its prompt and its sending look while the cover
        // slides down, as the web's form keeps its content while it
        // navigates (`AgentCreateForm.tsx:172-179`). Send stays off and the
        // draft, already removed, is not written again.
        created = true
        return chat
    }

    /// Uploads the queued files into the new chat's workspace; on any
    /// failure the empty chat is archived (`AgentCreatePage.tsx:319-352`).
    private func uploadWorkspaceFiles(_ files: [ComposerAttachment], chatID: String) async -> [ChatInputPart]? {
        var references: [ChatInputPart] = []
        var failedCount = 0
        for file in files {
            guard let data = queuedWorkspaceFiles[file.id] else {
                failedCount += 1
                continue
            }
            let id = file.id
            updateAttachment(id) { $0.beginUpload() }
            do {
                let response = try await uploads.run(
                    name: file.name, bytes: data.count, scope: draftStorageKey,
                    onProgress: { fraction in self.updateAttachment(id) { $0.reportUploaded(fraction) } },
                    operation: { [service] in try await service.uploadWorkspaceFile(chatID, file.name, file.mediaType, data, $0) }
                )
                // Queued again: a failed send archives this chat, and the
                // next one uploads the file to its own.
                updateAttachment(id) { $0.status = .uploaded }
                references.append(.workspaceFileReference(
                    path: response.path,
                    name: response.name,
                    size: response.size,
                    mediaType: nonEmpty(response.mediaType) ?? "application/octet-stream",
                    workspaceID: response.workspaceID
                ))
            } catch {
                failedCount += 1
                updateAttachment(id) { $0.status = .failed(workspaceUploadError(error)) }
            }
        }
        guard failedCount > 0 else { return references }
        await archiveUnusedChat(chatID)
        notice = CoderToast(
            style: .error,
            text: L10n.format(failedCount == 1 ? "newChat.workspaceFile.failed.one" : "newChat.workspaceFile.failed.other", failedCount)
        )
        return nil
    }

    private func archiveUnusedChat(_ chatID: String) async {
        do {
            try await service.archiveChat(chatID)
        } catch {
            notice = CoderToast(style: .error, text: L10n.string("newChat.error.cleanupFailed"))
        }
    }

    /// `archiveChatAfterFailedSend`: true when the archive found the
    /// message already sent (409), so the page navigates anyway.
    private func archiveAfterFailedSend(_ chatID: String) async -> Bool {
        do {
            try await service.archiveChat(chatID)
            return false
        } catch {
            if (error as? APIError)?.status == 409 { return true }
            notice = CoderToast(style: .error, text: L10n.string("newChat.error.cleanupFailed"))
            return false
        }
    }

    private func persistDraft() {
        guard usesStoredDraft else { return }
        storage.write(draftStorageKey, EditorContent(text: text, chips: chips).storedDraft)
    }
}

/// The create error as the page shows it (`AgentCreateForm.tsx:952-980`).
func chatDetailError(_ error: any Error) -> ChatDetailError {
    let response: APIErrorResponse? = if let apiError = error as? APIError, case .http(_, let response, _) = apiError { response } else { nil }
    let kind: ChatErrorKind = switch response?.kind {
    case "hook_denied": .hookDenied
    case "hook_dispatch_failed": .hookDispatchFailed
    default: .generic
    }
    return ChatDetailError(
        message: errorMessage(error, fallback: L10n.string("composer.error.unexpected")),
        detail: nonEmpty(response?.detail?.trimmingCharacters(in: .whitespacesAndNewlines)),
        kind: kind
    )
}

// MARK: - "/" menu

extension NewChatModel: SlashMenuHost {
    var slashService: ComposerSlashService { service.skills }
    var organizationID: String? { effectiveOrganization?.id }
    var skillProjectID: String? { selectedProject?.id }
    /// The page passes no workspace to the input (`AgentCreateForm.tsx`),
    /// so the menu has no workspace skills.
    var hasSkillWorkspace: Bool { false }
    var workspaceSkills: [SkillSummary]? { [] }
    /// A new chat has no conversation for a command to act on.
    var slashCommands: [ChatSlashCommand] { [] }
    /// The selected project's, wherever the page opened from; the web offers
    /// them only on the project page (`AgentCreateForm.tsx:1101`).
    var offersProjectActions: Bool { true }
    var isSendPending: Bool { isSubmitting }

    func showNotice(_ text: String, style: CoderToast.Style) {
        notice = CoderToast(style: style, text: text)
    }

    public func requestFocus() {
        focusRequest += 1
    }

    public func removeChip(at index: Int) {
        guard chips.indices.contains(index) else { return }
        chips.remove(at: index)
    }

    /// Drops chips whose scope changed (`AgentCreateForm.tsx:758-768`): an
    /// organization change takes its organization and project skills, a
    /// project change or no project its project skills.
    func reconcileSkillChipScope() {
        let scope = (organizationID: organizationID, projectID: skillProjectID)
        let last = skillChipScope ?? scope
        skillChipScope = scope
        let removed: Set<ChatSkillSource>
        if let lastOrganization = last.organizationID, lastOrganization != scope.organizationID {
            removed = [.org, .project]
        } else if scope.projectID == nil || last.projectID != scope.projectID {
            removed = [.project]
        } else {
            return
        }
        chips.removeAll { chip in
            if case .skill(let source, _) = chip { removed.contains(source) } else { false }
        }
    }
}

/// Why the new chat form is disabled, shown by `ChatAccessDeniedAlert`.
public enum NewChatDenial: Equatable, Sendable {
    case product
    /// The project's organization, by display name or name, when listed.
    case lockedOrganization(name: String?)

    /// The alert's body, before its docs link
    /// (`ChatAccessDeniedAlert.tsx:10-12`, `AgentCreateForm.tsx:280-287`).
    public var message: String {
        switch self {
        case .product: L10n.string("newChat.denied.product")
        case .lockedOrganization(let name?): L10n.format("newChat.denied.lockedOrganization", name)
        case .lockedOrganization(nil): L10n.string("newChat.denied.lockedOrganization.unnamed")
        }
    }
}

/// Where the "Debug with Coder Agents" prefill stands.
public enum DebugBuildPrefill: Equatable, Sendable {
    /// The page shows a spinner instead of the form (`AgentCreatePage.tsx:501-502`).
    case loading
    /// The prompt and log file fill the form.
    case ready
    /// "Could not load the workspace build or its logs", with the error.
    case loadFailed(String)
    /// "Nothing to debug": the build has not failed.
    case notFailed(WorkspaceBuild)
}

/// A new chat's first message as the chat shows it before its messages load.
public struct CreatedFirstMessage: Equatable, Sendable {
    public var chatID: String
    public var content: [ChatMessagePart]
    public var modelConfigID: String?
}
