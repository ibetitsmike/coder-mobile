import CoderAPI
import CoderModels
import Foundation
import QueryCache

// The plus menu's "MCP servers" and "Attach workspace" rows (docs/07
// sections 3.7 and 3.8): `AgentChatInput.tsx:1234-1329`, the MCP selection
// and workspace handlers of `AgentChatPage.tsx` and `updateChatWorkspace`
// (`queries/chats.ts:1863-1926`).
extension ComposerModel {
    // MARK: MCP servers

    /// The chat organization's enabled servers, nil until they load. The
    /// settings page shares the cache entry, so a sign-in there shows here.
    public var mcpServers: [MCPServerConfig]? {
        guard let organizationID else { return nil }
        return cache.data(.mcpServerConfigs(organizationID: organizationID), as: [MCPServerConfig].self)?.filter(\.enabled)
    }

    /// Tool cards look servers up among all of them, not the enabled ones,
    /// so a call keeps its icon after the server is turned off.
    var mcpIcons: [String: String] {
        Dictionary(allMCPServers.filter { !$0.iconURL.isEmpty }.map { ($0.id, $0.iconURL) }) { first, _ in first }
    }

    var mcpSlugIcons: [String: String] {
        Dictionary(allMCPServers.map { ($0.slug, $0.iconURL) }) { first, _ in first }
    }

    private var allMCPServers: [MCPServerConfig] {
        guard let organizationID else { return [] }
        return cache.data(.mcpServerConfigs(organizationID: organizationID), as: [MCPServerConfig].self) ?? []
    }

    /// The plus menu's MCP row and the MCP chip show once a server is
    /// enabled (`AgentChatInput.tsx:1288`, `:1360-1362`).
    public var offersMCPServers: Bool { !(mcpServers ?? []).isEmpty }

    public var mcpMenuRows: [MCPMenuRow] { ConversationFeature.mcpMenuRows(servers: mcpServers ?? [], selectedIDs: mcpServerIDs) }

    public var disconnectedMCPServerCount: Int { (mcpServers ?? []).filter(mcpServerNeedsSignIn).count }

    /// `handleMCPSelectionChange` (`AgentChatPage.tsx:220-225`): the choice
    /// lasts the visit, goes out with every send, and is saved for the
    /// organization.
    public func setMCPServer(_ id: String, enabled: Bool) {
        let ids = toggledMCPSelection(mcpServerIDs, serverID: id, enabled: enabled)
        pickedMCPServerIDs = ids
        if let organizationID { saveMCPSelection(ids, organizationID: organizationID, storage: drafts) }
    }

    /// Keeps the chat organization's MCP servers observed while the page
    /// shows.
    public func observeMCPServers() async {
        guard let organizationID else { return }
        let key = QueryKey.mcpServerConfigs(organizationID: organizationID)
        let service = service.plusMenu
        cache.observe(QueryDefinition(key: key) { try await service.mcpServers(organizationID) })
        defer { cache.release(key) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    // MARK: Workspace

    /// `canUpdateChatWorkspace` (`AgentChatPage.tsx:518`).
    public var canAttachWorkspace: Bool { chat != nil && !isArchived && !isViewerNotOwner }

    public var attachedWorkspaceID: String? { chat?.workspaceID }

    /// Workspaces in another organization than the chat's stay selectable
    /// only to clear a stale binding (`AgentChatInput.tsx:1521-1527`).
    public func isWorkspaceSelectable(_ workspace: Workspace) -> Bool {
        guard let organizationID, workspace.organizationID != organizationID else { return true }
        return workspace.id == attachedWorkspaceID
    }

    /// `workspaces({ q: "owner:me", limit: 0 })` (`ChatPageContent.tsx:423`).
    static let workspaceOptionsKey = QueryKey.workspacesAll(q: "owner:me")

    /// The user's own workspaces with the chat's linked workspace merged in
    /// (`ChatPageContent.tsx:424-428`), nil until the list loads.
    public var workspaceOptions: [Workspace]? {
        guard let list = cache.data(Self.workspaceOptionsKey, as: WorkspacesResponse.self)?.workspaces else { return nil }
        // The page can hold an older copy of the linked workspace than the list.
        let hidden = Set(list.filter { !$0.isTemplateAvailable }.map(\.id))
        let linked = linkedWorkspace.flatMap { $0.isTemplateAvailable && !hidden.contains($0.id) ? $0 : nil }
        return workspaceOptionsWithLinkedWorkspace(list.filter(\.isTemplateAvailable), linked: linked, ownerID: currentUserID)
    }

    /// The first load failed. The web shows an empty list instead; the
    /// sheet shows the error with Retry.
    public var workspaceOptionsError: String? {
        let state = cache.state(Self.workspaceOptionsKey)
        guard workspaceOptions == nil, state.status == .error, !state.isFetching, let error = state.error else { return nil }
        return errorMessage(error, fallback: L10n.string("composer.error.unexpected"))
    }

    /// `workspacesQuery.isLoading` disables the picker (`ChatPageContent.tsx:912`).
    public var isWorkspaceOptionsLoading: Bool { cache.state(Self.workspaceOptionsKey).isLoading }

    /// The chat's bound workspace as the page last read it (`workspace`,
    /// `AgentChatPage.tsx:185-189`), once it matches the binding.
    private var linkedWorkspace: Workspace? {
        guard let workspace = conversation.buildLogs.workspace, workspace.id == attachedWorkspaceID else { return nil }
        return workspace
    }

    /// Keeps the list observed while the page shows, as the web's page
    /// query does.
    public func observeWorkspaceOptions() async {
        let key = Self.workspaceOptionsKey
        cache.observe(QueryDefinition(key: key, fetch: service.plusMenu.workspaces))
        defer { cache.release(key) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Refetches the page's list, so a success also fills the cache.
    public func retryWorkspaceOptions() async {
        await cache.refetch(Self.workspaceOptionsKey)
    }

    /// Binds the workspace, or unbinds it when it is the bound one
    /// (`AgentChatInput.tsx:1538-1542`).
    public func toggleWorkspace(_ workspace: Workspace) async {
        guard isWorkspaceSelectable(workspace) else { return }
        await setWorkspace(workspace.id == attachedWorkspaceID ? nil : workspace.id)
    }

    /// "Detach workspace" (`handleRemoveWorkspace`, `AgentChatInput.tsx:529-531`).
    public func detachWorkspace() async {
        await setWorkspace(nil)
    }

    /// `handleWorkspaceChange` (`AgentChatPage.tsx:562-570`) through
    /// `updateChatWorkspace`: optimistic, rolled back with a toast on
    /// failure. The nil UUID clears the binding.
    func setWorkspace(_ workspaceID: String?) async {
        guard canAttachWorkspace, !isWorkspacePending, workspaceID != attachedWorkspaceID else { return }
        isWorkspacePending = true
        defer { isWorkspacePending = false }
        cache.cancelChatListRefetches()
        cache.cancelLoadedChatEntityRefetch(chatID)
        let previous = chat
        setCachedWorkspaceID(workspaceID)
        do {
            try await service.updateChat(UpdateChatRequest(workspaceID: workspaceID ?? nilUUID))
        } catch {
            if let previous { setCachedWorkspaceID(previous.workspaceID) }
            showNotice(errorMessage(error, fallback: L10n.string("composer.error.workspace")), style: .error)
        }
        cache.invalidateChatListQueries()
        cache.invalidateChatEntity(chatID)
        cache.invalidateChatsByWorkspace()
    }

    private func setCachedWorkspaceID(_ workspaceID: String?) {
        let chatID = chatID
        cache.updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.id == chatID else { return chat }
                var updated = chat
                updated.workspaceID = workspaceID
                return updated
            }
        }
        cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { chat in
            chat.map { var updated = $0; updated.workspaceID = workspaceID; return updated }
        }
    }
}

/// `getWorkspaceOptionsWithLinkedWorkspace` (`components/workspaceOptions.ts:4-27`):
/// a linked workspace the caller owns goes first when the list lacks it, or
/// replaces the list's copy.
func workspaceOptionsWithLinkedWorkspace(_ options: [Workspace], linked: Workspace?, ownerID: String?) -> [Workspace] {
    guard let linked, linked.ownerID == ownerID else { return options }
    guard let index = options.firstIndex(where: { $0.id == linked.id }) else { return [linked] + options }
    var options = options
    options[index] = linked
    return options
}
