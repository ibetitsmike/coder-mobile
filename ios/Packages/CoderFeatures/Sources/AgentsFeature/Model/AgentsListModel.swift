import CoderModels
import CoderRealtime
import Foundation
import Observation
import QueryCache
import os

/// The segmented control over the list (docs/12 D8). Each segment is a
/// preset of the same filter state the filter sheet edits.
public enum ChatQuickFilter: CaseIterable, Hashable, Sendable {
    case all
    case unread
    case openPR
    case working

    func apply(to params: ChatListParams) -> ChatListParams {
        let base = (archived: params.archived, sources: params.sources)
        return switch self {
        case .all: ChatListParams(archived: base.archived, sources: base.sources)
        case .unread: ChatListParams(archived: base.archived, chatStatus: .unread, sources: base.sources)
        case .openPR: ChatListParams(archived: base.archived, prStatuses: [.open], sources: base.sources)
        case .working: ChatListParams(archived: base.archived, statuses: [.running], sources: base.sources)
        }
    }

    /// The segment whose preset equals the current filters, if any.
    static func matching(_ params: ChatListParams) -> ChatQuickFilter? {
        allCases.first { $0.apply(to: params) == params }
    }
}

/// State of the Agents tab root (docs/10 screen 07, docs/06 sections 2 and 3).
@MainActor
@Observable
public final class AgentsListModel {
    public let cache: QueryCache
    public let currentUserID: String
    @ObservationIgnored let service: AgentsListService

    /// The sidebar filters (`AgentSidebarFilters`). The default sends
    /// `archived:false source:created_by_me` (docs/06 section 2.1).
    public private(set) var params: ChatListParams
    /// The project the list is scoped to, picked in the title menu
    /// (DECISIONS.md O8). Nil lists every chat. Narrow windows have no such
    /// choice (O19) and share this model, so they read the list of no project.
    public private(set) var projectID: String?
    /// The stored scope's label, the title until the project list loads.
    public private(set) var storedScopeLabel: String?
    /// Projects recently chosen as the scope on this device, newest first.
    public private(set) var recentProjectIDs: [String] = []
    public var groupBy: ChatListGroupBy = .date
    /// Sub-agent expansion, collapsed by default and kept in memory only (docs/06 section 2.6).
    public var expandedChatIDs: Set<String> = []
    /// Collapsed sections, in memory only (docs/06 section 2.7).
    public var collapsedSections: Set<ChatListSection.Kind> = []
    /// The conversation on screen, which keeps its row from showing the
    /// unread dot. Set it with `showChat(_:)`.
    public private(set) var activeChatID: String?
    /// The search and filter sheets, presented by `agentsListPresentations`
    /// so the regular layout's top bar and Command-K reach them too.
    public var isSearchPresented = false
    public var isFilterPresented = false
    /// The title menu's "All projects" picker.
    public var isAllProjectsPresented = false
    /// False after the watch stream dropped and before it reopened; nil before it first connects.
    public private(set) var isWatchConnected: Bool?

    /// Every decoded watch event, after the cache applied it.
    @ObservationIgnored public var onWatchEvent: (@MainActor (ChatWatchEvent) -> Void)?
    @ObservationIgnored public var onActivity: (@MainActor (Chat) -> Void)?
    /// The watch opened again. Events it missed are not sent again.
    @ObservationIgnored public var onWatchReconnect: (@MainActor () -> Void)?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    /// Per chat on screen or with an open stream: whether it was unread when
    /// opened, and whether its stream connected since, so the server read it.
    private struct ChatVisit {
        var wasUnread = false
        var readByStream = false
        var isStreamOpen = false
    }
    @ObservationIgnored private var chatVisits: [String: ChatVisit] = [:]
    /// Chats whose screen started its stream: from then on the server may
    /// have accepted it, and with that marked the chat read, even if the
    /// app never saw the stream open.
    @ObservationIgnored private var startedStreams: Set<String> = []
    /// Sends `read: true` for a chat (`ChatMutations.setRead`), so the
    /// lists refetch only after the server applied it.
    @ObservationIgnored public var markReadOnServer: (@MainActor (String) -> Void)?
    @ObservationIgnored private var observedModelOrganizations: Set<String> = []
    @ObservationIgnored private var observingProjects = false
    /// The project summaries and pins, shared with the other screens.
    /// Without them the title menu's marks come from the loaded chats.
    @ObservationIgnored public let pins: ProjectPins?
    @ObservationIgnored private var summariesRefresh: Task<Void, Never>?
    /// Watch events refetch the summaries at most once per this interval
    /// (`AgentsPageLayout.tsx:198-208`).
    @ObservationIgnored var summariesRefreshInterval: Duration = .seconds(1)
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private let scopeStore: ProjectScopeStore?
    @ObservationIgnored public var savedList: @MainActor () -> SavedChatList?
    private nonisolated static let log = Logger(subsystem: "com.coder.ios", category: "AgentsList")

    public static let defaultParams = ChatListParams(sources: [.createdByMe])

    /// The time rows and date sections are computed against.
    @ObservationIgnored public let clock: @MainActor () -> Date
    /// When the app left the front, until the server is heard after the return. A connection that is lost while the app sleeps is noticed only later.
    @ObservationIgnored private var leftFrontAt: Date?
    @ObservationIgnored private var isInFront = true
    /// The server cannot be reached (DECISIONS.md P82). Not for a connection that dropped and comes back.
    public private(set) var isOffline = false
    /// Some of the unfiltered rows come from the copies, and the server has not confirmed them.
    public private(set) var isListSaved = false
    /// Some of the rows on screen come from the copies, and the server has not confirmed them.
    public var showsSavedRows: Bool { isListSaved && params == Self.defaultParams }
    /// The server has not confirmed the rows on screen.
    public var isStale: Bool { isOffline || showsSavedRows }
    /// When the server last confirmed the unfiltered list.
    public private(set) var listConfirmedAt: Date?
    /// The chats of the saved list that open without a connection.
    public private(set) var keptChatIDs: Set<String> = []

    /// Moves the conversation on screen to `chatID`, or to none. Opening a
    /// chat clears its dot (`AgentsPageLayout.tsx:308-328`). Leaving it
    /// clears the dot again only if its stream connected, which is when the
    /// server marks it read (`exp_chats.go:4076-4081`); an unread chat whose
    /// stream never started gets its dot back.
    public func showChat(_ chatID: String?) {
        let left = activeChatID
        activeChatID = chatID
        if let left, left != chatID { leaveChat(left) }
        if let chatID, chatID != left {
            var visit = chatVisits[chatID] ?? ChatVisit()
            visit.wasUnread = cache.findChatOrChildInListCaches(chatID)?.hasUnread == true
            visit.readByStream = visit.isStreamOpen
            chatVisits[chatID] = visit
            cache.clearUnreadForOpenedChat(chatID)
            // Opening the chat marks it read, which changes its project's count.
            invalidateProjectSummariesSoon()
        }
    }

    /// The chat's stream opened or closed. A stream that opens marks the
    /// chat read on the server, as does its close.
    public func chatStream(_ chatID: String, isOpen: Bool) {
        var visit = chatVisits[chatID] ?? ChatVisit()
        visit.isStreamOpen = isOpen
        if isOpen { visit.readByStream = true }
        if chatID == activeChatID {
            chatVisits[chatID] = visit
        } else {
            if isOpen { cache.clearUnreadForLeftChat(chatID) }
            chatVisits[chatID] = isOpen ? visit : nil
        }
    }

    /// The chat's screen started its stream, whose upgrade request may now
    /// reach the server.
    public func chatStreamStarted(_ chatID: String) {
        startedStreams.insert(chatID)
    }

    /// The chat's screen stopped, closing its stream. The server marks the
    /// chat read on the close, after any list read already in flight, so a
    /// started stream sends `read: true` too: its refetch follows the
    /// server's answer.
    public func chatScreenStopped(_ chatID: String) {
        let started = startedStreams.remove(chatID) != nil
        if started, chatID == activeChatID { chatVisits[chatID]?.readByStream = true }
        chatStream(chatID, isOpen: false)
        if started { markReadOnServer?(chatID) }
    }

    private func leaveChat(_ chatID: String) {
        guard let visit = chatVisits[chatID] else { return }
        if visit.readByStream {
            cache.clearUnreadForLeftChat(chatID)
        } else if startedStreams.contains(chatID) {
            // The server may have read it already: no dot back, its answer wins.
            cache.invalidateChatListQueries()
            cache.invalidateChatSearches()
        } else if visit.wasUnread {
            cache.restoreUnreadForLeftChat(chatID)
        }
        // A stream still open, under a pushed chat, keeps its record.
        chatVisits[chatID] = visit.isStreamOpen ? visit : nil
    }

    public init(
        cache: QueryCache,
        service: AgentsListService,
        currentUserID: String,
        clock: @escaping @MainActor () -> Date = Date.init,
        scopeStore: ProjectScopeStore? = nil,
        pins: ProjectPins? = nil,
        savedList: @escaping @MainActor () -> SavedChatList? = { nil }
    ) {
        self.cache = cache
        self.pins = pins
        self.service = service
        self.currentUserID = currentUserID
        self.clock = clock
        self.scopeStore = scopeStore
        self.savedList = savedList
        params = Self.defaultParams
        if let scope = scopeStore?.scope {
            projectID = scope.projectID
            storedScopeLabel = scope.label
        }
        recentProjectIDs = scopeStore?.recentIDs ?? []
    }

    public func setInFront(_ value: Bool) {
        if !value && isInFront { leftFrontAt = clock() }
        isInFront = value
    }

    private func heardServer() {
        if leftFrontAt != nil { leftFrontAt = isInFront ? nil : clock() }
    }

    // MARK: Lifecycle

    /// Finds out whether the server can be reached, before the chat list is on screen.
    public func startWatching() {
        if watchTask == nil { startWatch() }
    }

    /// Starts the queries and the watch stream; call when the list appears.
    /// Safe to call on every appearance: queries are observed once.
    public func start() {
        startWatching()
        guard !isStarted else { return }
        isStarted = true
        // Stays loaded under every filter: `needsYouCount` reads it.
        observeUnscopedList(Self.defaultParams)
        observeList()
        Task { [weak self] in await self?.showSavedList() }
        cache.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        syncOrganizationQueries()
    }

    /// The app returned to the foreground (docs/12 D3): reconnect the watch,
    /// whose open handler refetches the lists, and refetch the stale queries
    /// that opted in.
    public func enterForeground() {
        startWatch()
        cache.refetchOnForeground()
        if showsProjects { cache.invalidate(.key(.chatProjects)) }
    }

    public func stop() {
        watchTask?.cancel()
        watchTask = nil
    }

    // MARK: Reading

    /// A scoped list shares the project page's key family, so watch events
    /// and mutations update it as they update that page.
    public var listKey: QueryKey { listKey(in: projectID) }
    public var listState: QueryState { cache.state(listKey) }

    public func listKey(in projectID: String?) -> QueryKey {
        if let projectID { .chatProjectList(projectID: projectID, params: params) } else { .chatList(params) }
    }

    /// When the server last confirmed the rows on screen.
    public func shownConfirmedAt(in projectID: String?) -> Date? {
        let key = listKey(in: projectID)
        if key == .chatList(Self.defaultParams) { return listConfirmedAt }
        return cache.state(key).dataUpdatedAt ?? listConfirmedAt
    }

    /// The server cannot be reached and the chat has no copy.
    public func isMissing(_ chat: Chat) -> Bool { isOffline && !keptChatIDs.contains(chat.id) }

    /// The copies are deleted.
    public func forgetSavedChats() { keptChatIDs = [] }

    /// The loaded pages flattened in server order, after the read filter
    /// `select`. A scoped list starts from the project's chats the
    /// unscoped list has loaded, whose copies are the freshest, adds the
    /// fetched ones it lacks and sorts newest first
    /// (`mergeProjectFolderChats`, `projectGrouping.ts:55-86`). Rows moved
    /// to another project since drop out. Until the project's first page
    /// arrives, none of its chats on the device means nothing is known yet,
    /// not an empty project: nil, so the list shows its skeleton
    /// (`ProjectFolderChats.tsx:99-106`).
    public var chats: [Chat]? { chats(in: projectID) }

    public func chats(in projectID: String?) -> [Chat]? {
        let fetched = cache.data(listKey(in: projectID), as: ChatPages.self)?.pages.flatMap(params.select)
        guard let projectID else { return fetched }
        let listed = cache.data(.chatList(params), as: ChatPages.self)?.pages.flatMap(params.select)
        var byID: [String: Chat] = [:]
        for chat in (fetched ?? []) + (listed ?? []) where chat.projectID == projectID {
            byID[chat.id] = chat
        }
        if fetched == nil, byID.isEmpty { return nil }
        return byID.values.sorted { $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id > $1.id }
    }

    /// The unarchived chats of the lists this screen keeps loaded, the
    /// unscoped list and, when scoped, the project's, for the title menu's
    /// marks and dot. Nothing is fetched per project, and other cached
    /// lists are left out so the list does not observe every cache key.
    public var loadedChats: [Chat] {
        var byID: [String: Chat] = [:]
        for key in Set([QueryKey.chatList(params), listKey]) {
            for chat in (cache.data(key, as: ChatPages.self)?.pages ?? []).joined() where !chat.archived {
                byID[chat.id] = chat
            }
        }
        return Array(byID.values)
    }

    /// The user's own chats that are unread and wait for the user or ended with
    /// an error, each once with its sub-agents (DECISIONS O19). They come from
    /// the unfiltered list, so filters and the project change nothing.
    public var needsYouCount: Int {
        func needsYou(_ chat: Chat) -> Bool {
            guard chat.id != activeChatID, chat.hasUnread, !chat.archived else { return false }
            return chat.shownStatus == .requiresAction || chat.shownStatus == .error || chat.asksWhileWorking
        }
        let rows = (cache.data(.chatList(Self.defaultParams), as: ChatPages.self)?.pages ?? []).joined()
        return Set(rows.lazy.filter { row in
            !row.archived && row.id != self.activeChatID && (needsYou(row) || row.children.contains(where: needsYou))
        }.map(\.id)).count
    }

    public var organizations: [Organization]? { cache.data(.organizations, as: [Organization].self) }

    /// Nil while the project list loads. With no organizations there is no
    /// project query and no Project filter (`ChatsSidebar.tsx:108-111`).
    public var projects: [ChatProject]? {
        guard let organizations else { return nil }
        if organizations.isEmpty { return [] }
        return cache.data(.chatProjects, as: [ChatProject].self)
    }

    public var showsProjects: Bool { !(organizations ?? []).isEmpty }

    /// The scoped project once the project list has it.
    public var scopedProject: ChatProject? {
        guard let projectID else { return nil }
        return projects?.first { $0.id == projectID }
    }

    /// Names from the models of every organization, and whether any is
    /// still loading (`useOrganizationChatModels.ts:12-31`). Build once per
    /// render, not per row.
    public var modelNames: ChatModelNames {
        guard let organizations else { return ChatModelNames(models: [], isLoading: true) }
        var all: [ChatModel] = []
        var isLoading = false
        for organization in organizations {
            let key = QueryKey.organizationChatModels(organizationID: organization.id)
            if let response = cache.data(key, as: OrganizationChatModelsResponse.self) {
                all += response.models
            } else if cache.state(key).status == .pending {
                isLoading = true
            }
        }
        return ChatModelNames(models: all, isLoading: isLoading)
    }

    public func content(now: Date) -> ChatListContent? { content(in: projectID, now: now) }

    public func content(in projectID: String?, now: Date) -> ChatListContent? {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("derive.content", span) }
        #endif
        guard let chats = chats(in: projectID) else { return nil }
        // Every row of a scoped list is in its project, so none is tagged.
        let tagged = projectID == nil ? projects : []
        return ChatListContent(chats: chats, currentUserID: currentUserID, projects: tagged, groupBy: groupBy, now: now)
    }

    // MARK: Filters

    public var quickFilter: ChatQuickFilter? { ChatQuickFilter.matching(params) }

    public func selectQuickFilter(_ filter: ChatQuickFilter) {
        setParams(filter.apply(to: params))
    }

    public func setParams(_ newValue: ChatListParams) {
        guard newValue != params else { return }
        releaseList()
        params = newValue
        observeList()
    }

    /// Scopes the list to a project, or back to every chat, keeping the
    /// filters and group-by (SPEC 8.3). The scope is stored and a chosen
    /// project goes to the front of the recent list.
    /// `label` names a project the project list does not have yet, as
    /// right after it is created.
    public func selectScope(_ projectID: String?, label knownLabel: String? = nil) {
        if let projectID {
            scopeStore?.recordChosen(projectID)
            recentProjectIDs = Array(([projectID] + recentProjectIDs.filter { $0 != projectID }).prefix(ProjectScopeStore.recentLimit))
        }
        guard projectID != self.projectID else { return }
        let label = knownLabel ?? projectID.flatMap { id in projects.flatMap { projectLabels($0)[id] } }
        storedScopeLabel = label
        scopeStore?.setScope(projectID.map { ProjectScopeStore.Scope(projectID: $0, label: label ?? "") })
        // The unscoped list stays observed, so a switch does not refetch it.
        if isStarted, self.projectID != nil { cache.release(listKey) }
        self.projectID = projectID
        if isStarted, let projectID { observeProjectList(projectID) }
    }

    /// After each project list refresh: a renamed project keeps the scope
    /// under its new label, a gone one returns the list to every chat and
    /// returns the label it had (SPEC rows 14 and 15).
    @discardableResult
    public func reconcileScope() -> String? {
        guard let projects else { return nil }
        scopeStore?.keepRecent(Set(projects.map(\.id)))
        recentProjectIDs = recentProjectIDs.filter { id in projects.contains { $0.id == id } }
        guard let projectID else { return nil }
        if ProjectScopeRules.reconcile(scopedProjectID: projectID, projects: projects) != nil {
            let label = projectLabels(projects)[projectID] ?? storedScopeLabel ?? ""
            if label != storedScopeLabel {
                storedScopeLabel = label
                scopeStore?.setScope(ProjectScopeStore.Scope(projectID: projectID, label: label))
            }
            return nil
        }
        let lost = storedScopeLabel
        selectScope(nil)
        return lost ?? ""
    }

    /// PR status, Chat status, Unread or a non-default Source is applied
    /// (`ChatsPanel.tsx:233-242`).
    public var hasResultFilters: Bool {
        !params.prStatuses.isEmpty || params.status != .all || !params.statuses.isEmpty
            || params.sources != Self.defaultParams.sources
    }

    /// The modified filters among PR status, Chat status, Source, Unread and
    /// archive status (`FilterPopover.tsx:179-197`).
    public var filterCount: Int {
        [
            !params.prStatuses.isEmpty,
            !params.statuses.isEmpty,
            params.sources != Self.defaultParams.sources,
            params.status == .unread,
            params.archived,
        ].filter { $0 }.count
    }

    /// "Reset filters" keeps the group-by (`FilterPopover.tsx:329-342`) and
    /// the scope.
    public func resetFilters() {
        setParams(Self.defaultParams)
    }

    public func setPRStatus(_ status: ChatListPRStatusFilter, selected: Bool) {
        var next = params
        next.prStatuses = ChatListPRStatusFilter.allCases.filter {
            $0 == status ? selected : params.prStatuses.contains($0)
        }
        setParams(next)
    }

    /// The selected chat statuses; all of them when none is filtered.
    public var selectedStatuses: [ChatStatus] {
        params.statuses.isEmpty ? ChatStatus.filterOrder : params.statuses
    }

    /// Unchecking the last status re-selects all (`FilterPopover.tsx:147-161`).
    /// All selected is stored as no filter so both share one cache key.
    public func setChatStatus(_ status: ChatStatus, selected: Bool) {
        let current = selectedStatuses
        let next = ChatStatus.filterOrder.filter { $0 == status ? selected : current.contains($0) }
        var params = params
        params.statuses = next.count == ChatStatus.filterOrder.count ? [] : next
        setParams(params)
    }

    /// The checked sources; both when no source term is sent.
    public var selectedSources: [ChatListSource] {
        params.sources.isEmpty ? ChatListSource.allCases : params.sources
    }

    /// Unchecking the last source resets to the default (`FilterPopover.tsx:163-177`).
    public func setSource(_ source: ChatListSource, selected: Bool) {
        let current = selectedSources
        let next = ChatListSource.allCases.filter { $0 == source ? selected : current.contains($0) }
        var params = params
        params.sources = next.isEmpty ? Self.defaultParams.sources : next
        setParams(params)
    }

    public func setUnread(_ unread: Bool) {
        var next = params
        next.status = unread ? .unread : .all
        setParams(next)
    }

    public func setArchived(_ archived: Bool) {
        var next = params
        next.archived = archived
        setParams(next)
    }

    /// "Clear filters" in the empty state keeps archive status and group-by
    /// (`ChatsPanel.tsx:475-483`).
    public func clearResultFilters() {
        setParams(ChatListParams(archived: params.archived, sources: Self.defaultParams.sources))
    }

    // MARK: Actions

    /// Pull to refresh: refetch every loaded page and wait.
    public func refresh() async { await refresh(in: projectID) }

    public func refresh(in projectID: String?) async {
        if projectID != nil, showsProjects { cache.invalidate(.key(.chatProjects)) }
        await cache.refetch(listKey(in: projectID))
    }

    public func retry() { retry(in: projectID) }

    public func retry(in projectID: String?) {
        cache.invalidate(.key(listKey(in: projectID)))
    }

    public func loadMore() { loadMore(in: projectID) }

    public func loadMore(in projectID: String?) {
        cache.fetchNextPage(listKey(in: projectID))
    }

    public func toggleExpanded(_ chatID: String) {
        if expandedChatIDs.contains(chatID) { expandedChatIDs.remove(chatID) } else { expandedChatIDs.insert(chatID) }
    }

    public func toggleSection(_ kind: ChatListSection.Kind) {
        if collapsedSections.contains(kind) { collapsedSections.remove(kind) } else { collapsedSections.insert(kind) }
    }

    // MARK: Internals

    /// `infiniteChats(getSidebarChatListInput(filters))` (`queries/chats.ts:1323-1368`).
    /// A scoped list is a project folder's query: the same `q` plus
    /// `project_id` (`infiniteProjectFolderChats`, `queries/chats.ts:1385-1397`).
    /// The web's sidebar list stays loaded beside its folders, and so does
    /// the unscoped list beside a scope: the title menu's marks and dot read
    /// it, and returning to All chats shows it at once.
    private func observeList() {
        guard isStarted else { return }
        observeUnscopedList(params)
        if let projectID { observeProjectList(projectID) }
    }

    private func observeUnscopedList(_ params: ChatListParams) {
        let defaultParams = Self.defaultParams
        let chats = service.chats
        let onReload: (@MainActor @Sendable () -> Void)?
        if params == defaultParams {
            onReload = { [weak self] in self?.listReloaded() }
        } else {
            onReload = nil
        }
        observeList(key: .chatList(params), onReload: onReload) { [weak self] offset in
            let page = try await chats(params, offset)
            if params == defaultParams, offset == 0 {
                await self?.firstPageArrived(page)
            }
            return page
        }
    }

    private var loadedChatIDs: Set<String> {
        var ids: Set<String> = []
        for key in cache.keys(matching: .chatListsAndProjectLists) {
            let rows = (cache.data(key, as: ChatPages.self)?.pages ?? []).joined()
            ids.formUnion(rows.flatMap { [$0.id] + $0.children.map(\.id) })
        }
        for key in cache.keys(matching: .chatSearches) {
            let rows = cache.data(key, as: [Chat].self) ?? []
            ids.formUnion(rows.flatMap { [$0.id] + $0.children.map(\.id) })
        }
        return ids
    }

    private func showSavedChats() async {
        guard let list = savedList() else { return }
        let key = QueryKey.chatList(Self.defaultParams)
        if let pages = cache.data(key, as: ChatPages.self), !isListSaved {
            let rows = Array(pages.pages.joined())
            let added = await list.openedChats(besides: rows).filter {
                cache.data(.chatEntity(chatID: $0.id), as: Chat.self)?.archived != true
            }
            if isOffline, !added.isEmpty {
                let updatedAt = cache.state(key).dataUpdatedAt
                cache.setData(key, as: ChatPages.self, updatedAt: updatedAt) { current in
                    guard var current else { return nil }
                    current.pages[current.pages.count - 1].append(contentsOf: added)
                    return current
                }
                isListSaved = true
            }
        }
        // The saved list can appear while this waits.
        var ids = loadedChatIDs
        while true {
            let kept = await list.kept(ids)
            guard savedList() != nil else { return }
            let now = loadedChatIDs
            if now == ids {
                keptChatIDs = kept
                return
            }
            ids = now
        }
    }

    private func showSavedList() async {
        guard let rows = await savedList()?.load() else { return }
        if listConfirmedAt != nil || cache.data(.chatList(Self.defaultParams), as: ChatPages.self) != nil {
            return
        }
        cache.setData(.chatList(Self.defaultParams), as: ChatPages.self) { _ in
            ChatPages(pages: [rows.chats], pageParams: [0])
        }
        isListSaved = true
        listConfirmedAt = rows.confirmedAt
        keptChatIDs = rows.kept
    }

    private func firstPageArrived(_ page: [Chat]) {
        heardServer()
        isOffline = false
        Task { await savedList()?.savePage(page) }
    }

    private func listReloaded() {
        isListSaved = false
        listConfirmedAt = clock()
    }

    private func observeProjectList(_ projectID: String) {
        let params = params
        let projectChats = service.projectChats
        observeList(key: .chatProjectList(projectID: projectID, params: params)) { offset in
            try await projectChats(projectID, params, offset)
        }
    }

    private func releaseList() {
        guard isStarted else { return }
        cache.release(listKey)
        if projectID != nil { cache.release(.chatList(params)) }
    }

    private func observeList(
        key: QueryKey,
        onReload: (@MainActor @Sendable () -> Void)? = nil,
        fetch: @escaping @Sendable (Int) async throws -> [Chat]
    ) {
        cache.observe(InfiniteQueryDefinition<[Chat]>(
            key: key,
            options: QueryOptions(retry: 3, refetchOnForeground: true),
            initialPageParam: 0,
            nextPageParam: { last, pages in ChatListParams.nextPageParam(lastPage: last, pageCount: pages.count) },
            fetchPage: { pageParam in try await fetch(ChatListParams.offset(forPageParam: pageParam)) },
            onReload: onReload
        ))
    }

    /// Projects and per-organization models depend on the organization
    /// list; call again whenever it changes.
    public func syncOrganizationQueries() {
        guard let organizations else { return }
        if !organizations.isEmpty, !observingProjects {
            observingProjects = true
            cache.observe(QueryDefinition(key: .chatProjects, fetch: service.projects))
            if let pins { cache.observe(pins.query) }
        }
        for organization in organizations where !observedModelOrganizations.contains(organization.id) {
            observedModelOrganizations.insert(organization.id)
            let fetch = service.models
            let id = organization.id
            cache.observe(QueryDefinition(
                key: .organizationChatModels(organizationID: id),
                fetch: { try await fetch(id) }
            ))
        }
    }

    private func startWatch() {
        watchTask?.cancel()
        let events = service.watch()
        watchTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .open:
                    heardServer()
                    let isReconnect = isWatchConnected == false
                    isWatchConnected = true
                    isOffline = false
                    cache.applyChatWatchOpen(activeChatID: activeChatID)
                    if isReconnect {
                        cache.retryFailed()
                        onWatchReconnect?()
                    }
                case .frame(let frame):
                    heardServer()
                    guard let watchEvent = await Self.decode(frame.data) else { continue }
                    #if DEBUG
                    let span = StreamPerfSpans.begin()
                    #endif
                    cache.applyChatWatchEvent(
                        watchEvent, activeChatID: activeChatID, hasPRStatusFilter: !params.prStatuses.isEmpty
                    )
                    #if DEBUG
                    StreamPerfSpans.end("watch.apply", span)
                    #endif
                    if watchEvent.kind == .forkChange {
                        for update in watchEvent.forkChange?.activity ?? [] {
                            if let chat = cache.findChatInListCaches(update.chatID) { onActivity?(chat) }
                        }
                        continue
                    }
                    if Self.changesProjectSummaries(watchEvent) { invalidateProjectSummariesSoon() }
                    onWatchEvent?(watchEvent)
                case .disconnected(let schedule):
                    if isWatchConnected == true, listConfirmedAt != nil {
                        listConfirmedAt = leftFrontAt ?? clock()
                    }
                    let wasOffline = isOffline
                    isWatchConnected = false
                    isOffline = schedule.isUnreachable
                    if !wasOffline && isOffline {
                        Task { [weak self] in await self?.showSavedChats() }
                    }
                case .unauthorized, .closed:
                    let wasOffline = isOffline
                    isWatchConnected = false
                    isOffline = false
                    if wasOffline { cache.retryFailed() }
                    return
                }
            }
        }
    }

    /// `shouldInvalidateProjectSummaries` (`AgentsPageLayout.tsx:131-148`):
    /// the summaries count top-level chats by status and project. A chat
    /// that pauses for input publishes only `action_required`.
    static func changesProjectSummaries(_ event: ChatWatchEvent) -> Bool {
        guard event.chat.parentChatID == nil else { return false }
        switch event.kind {
        case .projectChange: return true
        case .actionRequired, .created, .deleted, .statusChange: return event.chat.projectID != nil
        default: return false
        }
    }

    /// At most one summaries refetch per interval: unlike a debounce, events
    /// that keep arriving cannot postpone it.
    func invalidateProjectSummariesSoon() {
        guard pins != nil, summariesRefresh == nil else { return }
        let interval = summariesRefreshInterval
        summariesRefresh = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard let self else { return }
            summariesRefresh = nil
            cache.invalidate(.key(.chatProjectSummaries))
        }
    }

    /// A message that fails to parse is logged and skipped (`AgentsPageLayout.tsx:335-338`).
    @concurrent
    private static func decode(_ data: Data) async -> ChatWatchEvent? {
        do {
            return try WireJSON.decoder.decode(ChatWatchEvent.self, from: data)
        } catch {
            log.error("Skipping chat watch message: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
