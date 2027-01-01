import CoderModels
import Foundation
import Observation
import QueryCache

/// The search dialog (`ChatSearchDialog.tsx`, docs/06 section 4.2): filter
/// pills, free text, a 500 ms debounce and one `limit=50` request per query.
@MainActor
@Observable
public final class ChatSearchModel {
    public static let limit = 50
    /// `SEARCH_DEBOUNCE_MS` (`ChatSearchDialog.tsx:88`).
    static let debounce = Duration.milliseconds(500)
    /// `ChatSearchResults.tsx:28`.
    static let recentCount = 10

    /// A "Filter by" button (`ChatSearchDialog.tsx:42-71`). A nil default
    /// value inserts an incomplete pill the user completes by typing.
    public struct FilterDefinition: Identifiable, Sendable {
        public var key: String
        public var labelKey: String
        public var defaultValue: String?
        public var id: String { key }
    }

    public static let filterDefinitions: [FilterDefinition] = [
        FilterDefinition(key: "has_unread", labelKey: "search.filter.unread", defaultValue: "true"),
        FilterDefinition(key: "archived", labelKey: "search.filter.archived", defaultValue: "true"),
        FilterDefinition(key: "status", labelKey: "search.filter.status", defaultValue: nil),
        FilterDefinition(key: "pr_status", labelKey: "search.filter.prStatus", defaultValue: nil),
        FilterDefinition(key: "diff_url", labelKey: "search.filter.diffURL", defaultValue: nil),
    ]

    /// A pill in the search field. `value` is nil for the incomplete one.
    public struct Token: Identifiable, Hashable, Sendable {
        public var key: String
        public var value: String?
        public var id: String { key }
        public var label: String { "\(key):\(value ?? "")" }
    }

    public private(set) var filters: [ChatSearchFilter] = []
    public private(set) var incompleteKey: String?
    public private(set) var freeText = ""
    public private(set) var debouncedQuery: String?
    /// In a scoped list, search the project (the default) or every chat
    /// (SPEC 8.3). Changing it leaves the list's scope alone.
    public var searchesAllChats = false {
        didSet { if searchesAllChats != oldValue { observeCurrent() } }
    }

    @ObservationIgnored private let list: AgentsListModel
    @ObservationIgnored private let followsProject: Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var observedKey: QueryKey?
    /// The last query that returned data, shown while a newer one loads
    /// (`placeholderData: keepPreviousData`).
    private var previousKey: QueryKey?

    /// Without `followsProject` the list's project does not limit the search.
    public init(list: AgentsListModel, followsProject: Bool = true, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.list = list
        self.followsProject = followsProject
        self.sleep = sleep
    }

    var cache: QueryCache { list.cache }

    // MARK: Query (`ChatSearchDialog.tsx:195-214`)

    /// The incomplete pill's typed value counts as a filter, and its text is
    /// not also sent as free text.
    var queryFilters: [ChatSearchFilter] {
        let typed = freeText.trimmingCharacters(in: .whitespaces)
        if let incompleteKey, !typed.isEmpty {
            return filters + [ChatSearchFilter(key: incompleteKey, value: typed)]
        }
        return filters
    }

    var queryFreeText: String { incompleteKey == nil ? freeText : "" }

    public var currentQuery: String? { ChatSearchQuery.build(filters: queryFilters, freeText: queryFreeText) }

    public var hasActiveSearch: Bool {
        !queryFilters.isEmpty || !queryFreeText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Free text with a letter or digit gets the indexing note (`:207`).
    public var hasSearchText: Bool {
        queryFreeText.replacingOccurrences(of: "\"", with: "").unicodeScalars.contains {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
    }

    public var hasQuery: Bool { hasActiveSearch && debouncedQuery != nil }

    // MARK: Results

    /// The list's clock, so rows show the same relative times.
    public func now() -> Date { list.clock() }

    public var isOffline: Bool { list.isOffline }
    public var isStale: Bool { list.isStale }
    public func isMissing(_ chat: Chat) -> Bool { list.isMissing(chat) }

    public var recentChats: [Chat] { Array((list.chats(in: followsProject ? list.projectID : nil) ?? []).prefix(Self.recentCount)) }

    /// The project the search is limited to, if any.
    public var searchProjectID: String? { searchesAllChats || !followsProject ? nil : list.projectID }
    /// The scoped project's label for the search scope bar.
    public var scopeLabel: String? { followsProject ? list.scopeLabel : nil }

    private var currentKey: QueryKey? { debouncedQuery.map { .chatSearch(q: $0, projectID: searchProjectID) } }
    private var currentResults: [Chat]? { currentKey.flatMap { cache.data($0, as: [Chat].self) } }

    /// The results to show: the current query's, else the previous query's
    /// while the current one loads.
    public var results: [Chat]? {
        guard hasQuery else { return nil }
        if let currentResults { return currentResults }
        guard let previousKey, cache.state(currentKey!).error == nil else { return nil }
        return cache.data(previousKey, as: [Chat].self)
    }

    public var error: (any Error)? {
        guard hasQuery, let currentKey, currentResults == nil else { return nil }
        return cache.state(currentKey).error
    }

    /// Skeleton rows: the first load of a query with nothing to show.
    public var isLoading: Bool {
        guard hasQuery, error == nil else { return false }
        return (results ?? []).isEmpty && (currentResults == nil || cache.state(currentKey!).isFetching)
    }

    /// A small spinner over the previous query's results.
    public var isRefreshing: Bool { hasQuery && currentResults == nil && !(results ?? []).isEmpty }

    // MARK: Input

    public var tokens: [Token] {
        filters.map { Token(key: $0.key, value: $0.value) } + (incompleteKey.map { [Token(key: $0, value: nil)] } ?? [])
    }

    public var hasPills: Bool { !tokens.isEmpty }

    /// The search field removed pills (backspace or the token's delete).
    public func setTokens(_ newTokens: [Token]) {
        let kept = Set(newTokens.map(\.key))
        for token in tokens where !kept.contains(token.key) {
            removeFilter(token.key)
        }
    }

    /// The field's text changed. A space typed at the end runs the web's
    /// Space key handling, which can swallow it (`ChatSearchDialog.tsx:316-362`).
    public func setText(_ text: String) {
        if text == freeText + " ", handleCommitKey(isSpace: true) { return }
        freeText = text
        scheduleDebounce()
    }

    /// Return in the field: the web's Enter handling.
    public func submit() {
        _ = handleCommitKey(isSpace: false)
    }

    public var availableFilters: [FilterDefinition] {
        let used = Set(tokens.map(\.key))
        return Self.filterDefinitions.filter { !used.contains($0.key) }
    }

    public func addFilter(_ definition: FilterDefinition) {
        guard !tokens.contains(where: { $0.key == definition.key }) else { return }
        commitIncompleteFilter()
        if let value = definition.defaultValue {
            filters.append(ChatSearchFilter(key: definition.key, value: value))
        } else {
            incompleteKey = definition.key
            freeText = ""
        }
        scheduleDebounce()
    }

    public func removeFilter(_ key: String) {
        if incompleteKey == key {
            incompleteKey = nil
            freeText = ""
        } else {
            filters.removeAll { $0.key == key }
        }
        scheduleDebounce()
    }

    /// Returns true when the key press was consumed (`preventDefault`).
    private func handleCommitKey(isSpace: Bool) -> Bool {
        let typed = freeText.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return false }
        if let incompleteKey {
            let continuesList = isSpace && ChatSearchQuery.isCommaSeparated(key: incompleteKey) && typed.hasSuffix(",")
            guard !continuesList else { return false }
            commitIncompleteFilter()
            scheduleDebounce()
            return true
        }
        let extracted = ChatSearchQuery.extractTypedFilters(text: freeText, activeFilters: filters)
        guard extracted.consumed else { return false }
        let replacements = Dictionary(extracted.filters.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        var next = filters.map { replacements[$0.key] ?? $0 }
        for filter in extracted.filters where !filters.contains(where: { $0.key == filter.key }) {
            next.append(filter)
        }
        filters = next
        let remaining = extracted.remainingText.trimmingTrailingWhitespace()
        freeText = isSpace && !remaining.isEmpty ? remaining + " " : remaining
        scheduleDebounce()
        return true
    }

    private func commitIncompleteFilter() {
        let value = freeText.trimmingCharacters(in: .whitespaces)
        guard let key = incompleteKey, ChatSearchQuery.isValidFilterValue(key: key, value: value) else { return }
        let committed = ChatSearchQuery.isCommaSeparated(key: key) ? ChatSearchQuery.normalizeFilterValue(key: key, value: value) : value
        filters = filters.filter { $0.key != key } + [ChatSearchFilter(key: key, value: committed)]
        freeText = ""
        incompleteKey = nil
    }

    // MARK: Debounce and observation

    /// Unlike the global dialog, Find searches within the current list filters.
    func setSidebarText(_ text: String) {
        freeText = text
        applyDebounced(nil)
        previousKey = nil
        scheduleDebounce(currentQuery.map { list.params.queryString + " " + $0 })
    }

    private func scheduleDebounce() {
        scheduleDebounce(currentQuery)
    }

    private func scheduleDebounce(_ query: String?) {
        guard query != debouncedQuery else {
            debounceTask?.cancel()
            return
        }
        debounceTask?.cancel()
        let sleep = sleep
        debounceTask = Task { [weak self] in
            do { try await sleep(Self.debounce) } catch { return }
            self?.applyDebounced(query)
        }
    }

    func applyDebounced(_ query: String?) {
        if let currentKey, cache.hasData(currentKey) { previousKey = currentKey }
        debouncedQuery = query
        observeCurrent()
    }

    private func observeCurrent() {
        let key = hasQuery ? currentKey : nil
        guard key != observedKey else { return }
        if let observedKey { cache.release(observedKey) }
        observedKey = key
        guard let key, let query = debouncedQuery else { return }
        let search = list.service.search
        let projectID = searchProjectID
        cache.observe(QueryDefinition(key: key) { try await search(query, projectID) })
    }

    public func retry() { cache.invalidate(.chatSearches) }

    /// The dialog closed.
    public func stop() {
        debounceTask?.cancel()
        if let observedKey { cache.release(observedKey) }
        observedKey = nil
    }

    // MARK: Rows

    /// `last_turn_summary` trimmed, else "No summary available"
    /// (`ChatSearchResults.tsx:256-333`).
    public static func subtitle(for chat: Chat) -> String {
        let summary = chat.lastTurnSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return summary.isEmpty ? L10n.string("search.noSummary") : summary
    }

    public var resultCountText: String? {
        guard let results, !results.isEmpty else { return nil }
        if results.count == Self.limit { return L10n.string("search.firstResults") }
        return results.count == 1 ? L10n.string("search.oneResult") : L10n.format("search.results", results.count)
    }
}

private extension String {
    func trimmingTrailingWhitespace() -> String {
        var result = self
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return result
    }
}
