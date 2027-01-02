import CoderModels
import Foundation
import Observation
import QueryCache

/// The search over one project's chats: the search of the chat list
/// (`ChatSearchDialog.tsx`) with `project_id`. As in the sidebar, the text
/// adds to the filter of the list it searches.
@MainActor
@Observable
public final class ProjectChatSearch {
    public static let limit = 50
    /// `SEARCH_DEBOUNCE_MS` (`ChatSearchDialog.tsx:88`).
    static let debounce = Duration.milliseconds(500)

    public private(set) var text = ""
    /// The query on screen. Nil while the user types.
    private var key: QueryKey?

    @ObservationIgnored private let projectID: String
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let service: ProjectsService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let queries: QueryObservations
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    init(
        projectID: String, cache: QueryCache, service: ProjectsService,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.projectID = projectID
        self.cache = cache
        self.service = service
        self.sleep = sleep
        queries = QueryObservations(cache: cache)
    }

    private var query: String? {
        ChatSearchQuery.build(filters: [], freeText: text).map { ProjectPageModel.chatParams.queryString + " " + $0 }
    }

    public var isSearching: Bool { query != nil }

    public func setText(_ text: String) {
        guard text != self.text else { return }
        let previous = query
        self.text = text
        guard query != previous else { return }
        stop()
        key = nil
        guard isSearching else { return }
        debounceTask = Task { [weak self, sleep] in
            do { try await sleep(Self.debounce) } catch { return }
            self?.search()
        }
    }

    /// Searches now: Return in the field, and the page coming back.
    public func search() {
        debounceTask?.cancel()
        guard let query else { return }
        let key = QueryKey.chatSearch(q: query, projectID: projectID)
        self.key = key
        queries.observe(QueryDefinition(key: key) { [service, projectID] in try await service.search(projectID, query) })
    }

    func stop() {
        debounceTask?.cancel()
        queries.releaseAll()
    }

    public func retry() {
        if let key { cache.invalidate(.key(key)) }
    }

    func refresh() async {
        if let key { await cache.refetch(key) }
    }

    // MARK: Results

    private var found: [Chat]? { key.flatMap { cache.data($0, as: [Chat].self) } }

    /// Without the chats archived or moved away since. Nil until the server answers.
    public var results: [Chat]? { found?.filter { ProjectPageModel.shows($0, in: projectID) } }

    public var error: (any Error)? {
        guard let key, found == nil else { return nil }
        return cache.state(key).error
    }

    public var resultCountText: String? {
        guard let results, !results.isEmpty else { return nil }
        if found?.count == Self.limit { return L10n.string("search.firstResults") }
        return results.count == 1 ? L10n.string("search.oneResult") : L10n.format("search.results", results.count)
    }
}
