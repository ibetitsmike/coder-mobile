import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The Workspaces tab root (docs/08 section 1, docs/10 screen 19): the
/// filtered list, its polling, the status segment and the chat lookup.
@MainActor
@Observable
public final class WorkspacesListModel {
    /// `DEFAULT_RECORDS_PER_PAGE` (docs/08 section 1.2).
    public static let pageSize = 25

    /// The device-only status segment (docs/10 screen 19).
    public enum Segment: String, CaseIterable, Sendable {
        case all
        case running
        case stopped
        case failed

        public var status: WorkspaceStatus? {
            switch self {
            case .all: nil
            case .running: .running
            case .stopped: .stopped
            case .failed: .failed
            }
        }
    }

    public let cache: QueryCache
    @ObservationIgnored let service: WorkspacesService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    /// The chat lookup only runs when the user may use Agents (`WorkspacesPage.tsx:137-144`).
    public var canUseAgents: Bool {
        didSet { if canUseAgents != oldValue { loadChats() } }
    }

    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isServerUnreachable: @MainActor () -> Bool = { false }
    public var isOffline: Bool { isServerUnreachable() }
    public private(set) var isListSaved = false
    /// The server has not confirmed the rows on screen.
    public var isStale: Bool { isOffline || (isListSaved && query == WorkspaceFilterQuery.fallback) }
    @ObservationIgnored public var savedList: @MainActor () -> SavedWorkspaceList? = { nil }

    public private(set) var query: String = WorkspaceFilterQuery.fallback
    public var isFilterPresented = false
    public var isSearchVisible = false
    /// Workspace ID to its latest chat ID.
    public var chatsByWorkspace: [String: String] {
        guard let chatLookupKey else { return [:] }
        return cache.data(chatLookupKey, as: [String: String].self) ?? [:]
    }
    private var chatLookupKey: QueryKey?
    /// The segment counts from the last load without a status chip.
    public struct SegmentTally: Sendable {
        /// The query the tally was taken for, without its status.
        public var base: String
        /// The server's `count`.
        public var all: Int
        /// Per-status tallies of the loaded rows; nil until every page is
        /// loaded, as a partial tally would show false zeroes.
        public var byStatus: [WorkspaceStatus: Int]?
    }

    public private(set) var unfilteredTally: SegmentTally?

    /// When the server last confirmed the user's own workspaces.
    private var confirmedAt: Date?
    @ObservationIgnored private let queries: QueryObservations
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pageUpdatesTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    public init(
        cache: QueryCache,
        service: WorkspacesService,
        canUseAgents: Bool,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
        self.canUseAgents = canUseAgents
        self.sleep = sleep
    }

    isolated deinit {
        pollTask?.cancel()
        pageUpdatesTask?.cancel()
        searchTask?.cancel()
    }

    // MARK: Lifecycle

    /// Starts the list query and its polling; call when the list appears.
    public func start() {
        if !isStarted {
            isStarted = true
            observeList()
            Task { [weak self] in await self?.showSavedList() }
            queries.observe(QueryDefinition(key: .templates, fetch: service.templates))
        }
        startPolling()
    }

    /// Polling only runs while the list is on screen (docs/10 screen 19).
    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        pageUpdatesTask?.cancel()
        pageUpdatesTask = nil
        loadChats()
    }

    /// "Window regains focus: always refetch" (docs/08 section 1.4).
    public func enterForeground() {
        guard isStarted else { return }
        Task { await refresh() }
        startPolling()
    }

    // MARK: Reading

    public var listKey: QueryKey { .workspaces(q: query) }
    public var listState: QueryState { cache.state(listKey) }
    /// When the server last confirmed the rows on screen.
    public var shownConfirmedAt: Date? { query == WorkspaceFilterQuery.fallback ? confirmedAt : listState.dataUpdatedAt }
    public var filter: WorkspaceFilterQuery { WorkspaceFilterQuery(query) }

    private var pages: InfiniteData<WorkspacesResponse>? {
        cache.data(listKey, as: InfiniteData<WorkspacesResponse>.self)
    }

    /// The loaded pages in server order, without the duplicates a shifted
    /// offset can bring.
    public var workspaces: [Workspace]? {
        guard let pages else { return nil }
        var seen: Set<String> = []
        return pages.pages.flatMap(\.workspaces).filter { seen.insert($0.id).inserted }
    }

    /// The workspace as the list has it, for its page while the server cannot be reached.
    public func listed(owner: String, name: String) -> (workspace: Workspace, confirmedAt: Date)? {
        let key: QueryKey = .workspaces(q: WorkspaceFilterQuery.fallback)
        guard let pages = cache.data(key, as: InfiniteData<WorkspacesResponse>.self) else { return nil }
        guard let workspace = pages.pages.flatMap(\.workspaces).first(where: { $0.ownerName == owner && $0.name == name }) else {
            return nil
        }
        guard let confirmedAt else { return nil }
        return (workspace, confirmedAt)
    }

    /// `count`, the total across all pages.
    public var totalCount: Int? { pages?.pages.last?.count }

    public var templates: [Template] { cache.data(.templates, as: [Template].self) ?? [] }

    /// An invalid `q` answers 400 with validations, shown under the filter
    /// instead of a page error (docs/08 section 1.1).
    public var queryValidationMessage: String? {
        guard let error = listState.error as? APIError, error.status == 400 else { return nil }
        return errorDetail(error) ?? error.message
    }

    public var segment: Segment {
        Segment.allCases.first { $0.status == filter.status } ?? .all
    }

    /// A filter is set beside the search text.
    public var hasFilter: Bool {
        var filter = filter
        filter.freeText = ""
        return filter.query != WorkspaceFilterQuery.fallback
    }

    /// The phone's groups (DECISIONS O19), without the empty ones. A
    /// workspace that starts is under Running, every other one that neither
    /// runs nor failed under Stopped, as on Android.
    static func groups(_ workspaces: [Workspace]) -> [(segment: Segment, workspaces: [Workspace])] {
        let bySegment = Dictionary(grouping: workspaces) { workspace -> Segment in
            switch workspace.latestBuild.status {
            case .running, .starting, .pending: .running
            case .failed: .failed
            default: .stopped
            }
        }
        return [Segment.running, .failed, .stopped].compactMap { segment in
            bySegment[segment].map { (segment, $0) }
        }
    }

    static func inShownOrder(_ workspaces: [Workspace], isGrouped: Bool) -> [Workspace] {
        isGrouped ? groups(workspaces).flatMap(\.workspaces) : workspaces
    }

    /// The count beside a segment: the response's `count` for the selected
    /// one, else the tally of the last unfiltered load of the same query
    /// (docs/10 screen 19: counts come from the loaded result).
    public func count(for segment: Segment) -> Int? {
        if segment == self.segment { return totalCount }
        guard let tally = unfilteredTally, tally.base == baseQuery else { return nil }
        guard let status = segment.status else { return tally.all }
        return tally.byStatus.map { $0[status] ?? 0 }
    }

    /// The query without its status chip.
    private var baseQuery: String {
        var filter = filter
        filter.status = nil
        return filter.query
    }

    // MARK: Changing the query

    public func setQuery(_ newValue: String) {
        let trimmed = newValue.trimmingCharacters(in: .whitespaces)
        guard trimmed != query else { return }
        queries.release(listKey)
        query = trimmed
        loadChats()
        observeList()
        startPolling()
    }

    public func selectSegment(_ segment: Segment) {
        var filter = filter
        filter.status = segment.status
        setQuery(filter.query)
    }

    /// The search field edits the query's free text (docs/10 screen 19).
    /// Return and Clear apply it at once (`useFilterCombobox.ts:1608-1618`).
    public func setSearchText(_ text: String) {
        searchTask?.cancel()
        applySearchText(text)
    }

    /// `SEARCH_DEBOUNCE_MS` (`FilterCombobox/queries.ts:9`).
    nonisolated static let searchDebounce = Duration.milliseconds(300)

    /// Typing applies the text after the web's debounce
    /// (`useFilterCombobox.ts:408-415`, `1438-1443`). A `key:value` token
    /// still being typed waits for a trailing space so a half-typed chip
    /// such as `status:runn` is never sent (`1417-1436`). The web withholds
    /// only its chip keys; any key is withheld here, since a half-typed
    /// server key such as `has-agent:conn` would fail validation. The web
    /// also withholds text matching a filter option so its dropdown can
    /// suggest it; iOS has no such dropdown, so that text is applied.
    public func typeSearchText(_ text: String) {
        searchTask?.cancel()
        let settled = Self.settledSearchText(text)
        let sleep = sleep
        searchTask = Task { [weak self] in
            do { try await sleep(Self.searchDebounce) } catch { return }
            guard !Task.isCancelled else { return }
            self?.applySearchText(settled)
        }
    }

    static func settledSearchText(_ text: String) -> String {
        guard let last = text.last, !last.isWhitespace else { return text }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard let inProgress = tokens.last, inProgress.contains(":") else { return text }
        return tokens.dropLast().joined(separator: " ")
    }

    /// Chip tokens in the text replace the applied chip of their key rather
    /// than repeat it, so `q` never carries two values for one key
    /// (`composeTypedQuery`, `useFilterCombobox.ts:1297-1312`).
    private func applySearchText(_ text: String) {
        var filter = filter
        let typed = WorkspaceFilterQuery(text)
        for chip in typed.chips {
            // `owner` and its widened `user` scope are one category.
            if chip.key == "owner" || chip.key == "user" {
                filter.replaceOwner(key: chip.key, value: chip.value)
            } else {
                filter.set(chip.key, chip.value)
            }
        }
        filter.freeText = typed.freeText
        setQuery(filter.query)
    }

    /// The filter offers a search for an owner once the server says that the
    /// user may list users.
    public private(set) var canSearchOwners = false

    public func checkOwnerSearch() async {
        guard !canSearchOwners else { return }
        canSearchOwners = (try? await service.canViewUsers()) ?? false
    }

    public func searchOwners(_ text: String) async throws -> [MinimalUser] {
        try await service.users(text.trimmingCharacters(in: .whitespaces))
    }

    /// An owner that is neither "me" nor everyone.
    public var chosenOwner: String? {
        filter.owner.flatMap { $0 == "me" ? nil : $0 }
    }

    public func chooseOwner(_ username: String) {
        var filter = filter
        filter.owner = username
        setQuery(filter.query)
    }

    /// "Reset filter" restores the web's fallback.
    public func resetFilter() {
        setQuery(WorkspaceFilterQuery.fallback)
    }

    // MARK: Actions

    public func refresh() async {
        await cache.refetch(listKey)
        afterLoad()
    }

    public func retry() {
        cache.invalidate(.key(listKey))
        startPolling()
    }

    public func loadMore() {
        cache.fetchNextPage(listKey)
    }

    // MARK: Internals

    private func showSavedList() async {
        guard let page = await savedList()?.load() else { return }
        let key: QueryKey = .workspaces(q: WorkspaceFilterQuery.fallback)
        if confirmedAt != nil || cache.data(key, as: InfiniteData<WorkspacesResponse>.self) != nil { return }
        cache.setData(key, as: InfiniteData<WorkspacesResponse>.self) { _ in
            InfiniteData(pages: [page.response], pageParams: [0])
        }
        isListSaved = true
        confirmedAt = page.confirmedAt
    }

    private func confirmed(_ response: WorkspacesResponse) {
        isListSaved = false
        confirmedAt = .now
        Task { await savedList()?.save(response) }
    }

    private func observeList() {
        let query = query
        let fetch = service.workspaces
        let pageSize = Self.pageSize
        queries.observe(InfiniteQueryDefinition<WorkspacesResponse>(
            key: .workspaces(q: query),
            options: QueryOptions(refetchOnForeground: true),
            initialPageParam: 0,
            nextPageParam: { last, pages in
                let loaded = pages.reduce(0) { $0 + $1.workspaces.count }
                return loaded < last.count && !last.workspaces.isEmpty ? pages.count : nil
            },
            fetchPage: { [weak self] page in
                let response = try await fetch(query, pageSize, page * pageSize)
                if query == WorkspaceFilterQuery.fallback && page == 0 {
                    await self?.confirmed(response)
                }
                return response
            }
        ))
    }

    /// `refetchInterval` (`WorkspacesPage.tsx:112-128`): 5 seconds before the
    /// first response and while any build is in a transition, 30 otherwise;
    /// none after an error.
    var pollInterval: Duration? {
        if listState.error != nil { return nil }
        guard let workspaces else { return .seconds(5) }
        return workspaces.contains { activeBuildStatuses.contains($0.latestBuild.status) } ? .seconds(5) : .seconds(30)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard let interval = self?.pollInterval else { return }
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled, let self else { return }
                await self.cache.refetch(self.listKey)
            }
        }
        pageUpdatesTask?.cancel()
        pageUpdatesTask = Task { [weak self] in
            var lastUpdate: Date?
            for await updatedAt in Observations({ [weak self] in self?.listState.dataUpdatedAt }) {
                guard !Task.isCancelled else { break }
                guard lastUpdate != updatedAt else { continue }
                lastUpdate = updatedAt
                self?.afterLoad()
            }
        }
    }

    private func afterLoad() {
        guard let workspaces else { return }
        if filter.status == nil, let count = totalCount {
            var tally: [WorkspaceStatus: Int] = [:]
            for workspace in workspaces { tally[workspace.latestBuild.status, default: 0] += 1 }
            unfilteredTally = SegmentTally(base: baseQuery, all: count, byStatus: workspaces.count >= count ? tally : nil)
        }
        loadChats()
    }

    /// `getChatsByWorkspace` for the loaded rows (`WorkspacesPage.tsx:137-144`).
    private func loadChats() {
        let ids = canUseAgents && pageUpdatesTask != nil ? (workspaces ?? []).map(\.id).sorted() : []
        let key: QueryKey? = ids.isEmpty ? nil : .chatsByWorkspace(workspaceIDs: ids)
        guard chatLookupKey != key else { return }
        if let chatLookupKey { queries.release(chatLookupKey) }
        chatLookupKey = key
        guard let key else { return }
        let fetch = service.chatsByWorkspace
        queries.observe(QueryDefinition(key: key) { try await fetch(ids) })
    }
}
