import CoderModels
import Foundation
import Observation

/// `status` of a react-query query.
public enum QueryStatus: Sendable, Equatable {
    case pending
    case success
    case error
}

/// `fetchStatus` of a react-query query, with next-page fetches told apart
/// as `isFetchingNextPage` does.
public enum FetchStatus: Sendable, Equatable {
    case idle
    case fetching
    case fetchingNextPage
}

/// What a view reads about one key besides its data.
public struct QueryState: Sendable {
    public var status: QueryStatus
    public var fetchStatus: FetchStatus
    public var error: (any Error)?
    public var dataUpdatedAt: Date?
    public var isInvalidated: Bool
    public var hasNextPage: Bool

    /// First load in flight: no data yet.
    public var isLoading: Bool { status == .pending && fetchStatus != .idle }
    public var isFetching: Bool { fetchStatus != .idle }

    static let empty = QueryState(
        status: .pending, fetchStatus: .idle, error: nil, dataUpdatedAt: nil, isInvalidated: false, hasNextPage: false
    )
}

/// `InfiniteData`: the loaded pages and the parameter each was fetched with.
public struct InfiniteData<Page: Sendable>: Sendable {
    public var pages: [Page]
    public var pageParams: [Int]

    public init(pages: [Page], pageParams: [Int]) {
        self.pages = pages
        self.pageParams = pageParams
    }
}

extension InfiniteData: Equatable where Page: Equatable {}

/// Per-query options. Defaults are the web's `QueryClient` defaults
/// (`site/src/App.tsx:16-23`): no retry, no refetch on focus, stale at once.
public struct QueryOptions: Sendable {
    public var retry: Int
    /// react-query's function form of `retry`: called with the failures
    /// before this one and the error; when set it decides instead of `retry`.
    public var shouldRetry: (@Sendable (_ failureCount: Int, _ error: any Error) -> Bool)?
    public var staleTime: Duration
    /// `refetchOnWindowFocus`; the app refetches on return to the foreground
    /// instead (docs/12 D3).
    public var refetchOnForeground: Bool
    /// How long a key keeps its entry after its last observer releases it;
    /// react-query's default `gcTime` is 5 minutes.
    public var gcTime: Duration

    public init(
        retry: Int = 0,
        shouldRetry: (@Sendable (_ failureCount: Int, _ error: any Error) -> Bool)? = nil,
        staleTime: Duration = .zero,
        refetchOnForeground: Bool = false,
        gcTime: Duration = .seconds(300)
    ) {
        self.retry = retry
        self.shouldRetry = shouldRetry
        self.staleTime = staleTime
        self.refetchOnForeground = refetchOnForeground
        self.gcTime = gcTime
    }

    func retries(after failureCount: Int, error: any Error) -> Bool {
        shouldRetry?(failureCount, error) ?? (failureCount < retry)
    }
}

/// A plain query: one fetch produces the whole value.
public struct QueryDefinition<Value: Sendable>: Sendable {
    public var key: QueryKey
    public var options: QueryOptions
    public var fetch: @Sendable () async throws -> Value

    public init(key: QueryKey, options: QueryOptions = QueryOptions(), fetch: @escaping @Sendable () async throws -> Value) {
        self.key = key
        self.options = options
        self.fetch = fetch
    }
}

/// An infinite query with integer page parameters.
public struct InfiniteQueryDefinition<Page: Sendable>: Sendable {
    public var key: QueryKey
    public var options: QueryOptions
    public var initialPageParam: Int
    public var nextPageParam: @Sendable (_ lastPage: Page, _ pages: [Page]) -> Int?
    public var fetchPage: @Sendable (_ pageParam: Int) async throws -> Page
    /// Runs when a first load or a refetch, with all its pages, is in the cache. Not for a next page.
    public var onReload: (@MainActor @Sendable () -> Void)?

    public init(
        key: QueryKey,
        options: QueryOptions = QueryOptions(),
        initialPageParam: Int,
        nextPageParam: @escaping @Sendable (_ lastPage: Page, _ pages: [Page]) -> Int?,
        fetchPage: @escaping @Sendable (_ pageParam: Int) async throws -> Page,
        onReload: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.key = key
        self.options = options
        self.initialPageParam = initialPageParam
        self.nextPageParam = nextPageParam
        self.fetchPage = fetchPage
        self.onReload = onReload
    }
}

/// A keyed cache with invalidation, mirroring the parts of react-query the
/// web's data layer relies on (docs/02, Mirroring the web data layer).
///
/// A key is fetched only while something observes it, invalidation refetches
/// observed keys, and stream handlers write into it with `setData`, exactly
/// as the web's handlers call `setQueryData`.
///
/// Observation is per key, so a view re-renders only for the keys it read:
/// `data` and `hasData` track the key's value, `state` its value and fetch
/// state, `keys(matching:)` the set of keys. A fetch whose result equals the
/// cached value (`Equatable`) keeps the cached value and leaves value readers
/// alone, as react-query's `structuralSharing` does.
@MainActor
@Observable
public final class QueryCache {
    @ObservationIgnored private var entries: [QueryKey: Entry] = [:]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    /// `sleep` waits between retries; tests pass one that returns at once.
    public init(
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.sleep = sleep
    }

    // MARK: Observing

    /// Starts observing a plain query and fetches it when it has no data or is stale.
    public func observe<Value: Sendable>(_ definition: QueryDefinition<Value>) {
        let fetch = definition.fetch
        register(definition.key, options: definition.options, runner: Runner(
            run: { _, _ in try await fetch() },
            hasNextPage: { _ in false },
            onReload: nil
        ))
    }

    /// Starts observing an infinite query and fetches it when it has no data or is stale.
    public func observe<Page: Sendable>(_ definition: InfiniteQueryDefinition<Page>) {
        register(definition.key, options: definition.options, runner: Runner(
            run: { mode, current in
                try await Self.runInfinite(definition, mode: mode, current: current as? InfiniteData<Page>)
            },
            hasNextPage: { value in
                guard let data = value as? InfiniteData<Page>, let last = data.pages.last else { return false }
                return definition.nextPageParam(last, data.pages) != nil
            },
            onReload: definition.onReload
        ))
    }

    /// Stops one observation. Once no observer is left the entry is removed
    /// after its `gcTime`, unless the key is observed again first.
    public func release(_ key: QueryKey) {
        guard var entry = entries[key] else { return }
        entry.observers = max(0, entry.observers - 1)
        if entry.observers == 0 {
            entry.gcTask?.cancel()
            let gcTime = entry.options.gcTime
            entry.gcTask = Task { [weak self] in
                do { try await Task.sleep(for: gcTime) } catch { return }
                if !Task.isCancelled { self?.collect(key) }
            }
        }
        // Observer counts and gc are not observable state.
        entries[key] = entry
    }

    // MARK: Reading

    public func data<Value>(_ key: QueryKey, as type: Value.Type = Value.self) -> Value? {
        access(keyPath: \.[observed: .value(key)])
        return entries[key]?.value as? Value
    }

    public func hasData(_ key: QueryKey) -> Bool {
        access(keyPath: \.[observed: .value(key)])
        return entries[key]?.value != nil
    }

    /// Whether something observes the key. The cache refetches only those,
    /// so an entry without an observer can be out of date.
    func isObserved(_ key: QueryKey) -> Bool { (entries[key]?.observers ?? 0) > 0 }

    public func state(_ key: QueryKey) -> QueryState {
        access(keyPath: \.[observed: .value(key)])
        access(keyPath: \.[observed: .state(key)])
        guard let entry = entries[key] else { return .empty }
        return QueryState(
            status: entry.status,
            fetchStatus: entry.fetchStatus,
            error: entry.error,
            dataUpdatedAt: entry.updatedAt,
            isInvalidated: entry.isInvalidated,
            hasNextPage: entry.value.map { entry.runner?.hasNextPage($0) ?? false } ?? false
        )
    }

    /// Keys with an entry, data or not, that match the filter (`getQueriesData`).
    public func keys(matching filter: QueryFilter) -> [QueryKey] {
        access(keyPath: \.[observed: .keySet])
        return entries.keys.filter(filter.matches)
    }

    // MARK: Writing

    /// `setQueryData`. A `nil` result leaves the entry unchanged.
    /// `updatedAt` is when the server gave the data, for data that was saved.
    public func setData<Value: Sendable>(
        _ key: QueryKey, as type: Value.Type = Value.self, updatedAt: Date? = nil, _ update: (Value?) -> Value?
    ) {
        let current = entries[key]?.value as? Value
        guard let next = update(current) else { return }
        #if DEBUG
        StreamPerfSpans.count("query.setData")
        #endif
        let timestamp = updatedAt ?? now()
        write(key) { entry in
            entry.setValue(next)
            entry.status = .success
            entry.error = nil
            entry.updatedAt = timestamp
            entry.isInvalidated = false
        }
    }

    /// `setQueryData` over every cached key in the filter whose data has this type.
    public func updateAll<Value: Sendable>(matching filter: QueryFilter, as type: Value.Type = Value.self, _ update: (QueryKey, Value) -> Value) {
        for key in keys(matching: filter) {
            guard let current = entries[key]?.value as? Value else { continue }
            setData(key, as: Value.self) { _ in update(key, current) }
        }
    }

    // MARK: Fetch control

    /// `invalidateQueries`: marks the keys stale and refetches the observed
    /// ones. An in-flight fetch of a key that has data is restarted; a first
    /// load in flight is kept (react-query `cancelRefetch`).
    public func invalidate(_ filter: QueryFilter) {
        for key in keys(matching: filter) {
            write(key) { $0.isInvalidated = true }
            guard let entry = entries[key], entry.observers > 0 else { continue }
            if entry.value == nil, entry.fetchStatus != .idle { continue }
            startFetch(key, mode: entry.value == nil ? .initial : .refetch)
        }
    }

    /// Loads again what failed, for when the server can be reached again.
    public func retryFailed() {
        let failedKeys = entries.filter { $0.value.error != nil }.map { $0.key }
        for key in failedKeys {
            invalidate(.key(key))
        }
    }

    /// Refetches one key now and waits for it, for pull to refresh.
    public func refetch(_ key: QueryKey) async {
        guard let entry = entries[key], entry.runner != nil else { return }
        await startFetch(key, mode: entry.value == nil ? .initial : .refetch)?.value
    }

    /// `cancelQueries` restricted to background refetches: first loads and
    /// next-page fetches keep running (`queries/chats.ts:1138-1169`).
    public func cancelRefetches(_ filter: QueryFilter) {
        for key in keys(matching: filter) {
            guard entries[key]?.fetchMode == .refetch else { continue }
            write(key) { $0.stopFetch() }
        }
    }

    /// The keys in the filter with a background refetch in flight.
    public func keysRefetching(_ filter: QueryFilter) -> [QueryKey] {
        keys(matching: filter).filter { entries[$0]?.fetchMode == .refetch }
    }

    /// Runs `write` again after the key's refetch in flight lands, over its
    /// answer, which may predate the write. Dropped if the refetch fails
    /// or is cancelled or restarted.
    public func replayAfterRefetch(_ key: QueryKey, _ write: @escaping @MainActor () -> Void) {
        guard entries[key]?.fetchMode == .refetch else { return }
        self.write(key) { $0.replays.append(write) }
    }

    /// `invalidate`, except that a refetch in flight is kept and one more
    /// runs after it, so writes that keep arriving cannot restart it forever.
    public func invalidateAfterRefetch(_ filter: QueryFilter) {
        for key in keys(matching: filter) {
            guard entries[key]?.fetchMode == .refetch else {
                invalidate(.key(key))
                continue
            }
            write(key) { entry in
                entry.isInvalidated = true
                entry.refetchQueued = true
            }
        }
    }

    /// `cancelQueries`: stops every fetch in the filter, first loads and
    /// next pages included, and keeps the data. A cancelled first load stays
    /// pending until the next invalidation starts it again, as on the web.
    public func cancel(_ filter: QueryFilter) {
        for key in keys(matching: filter) {
            guard let entry = entries[key], entry.fetchStatus != .idle else { continue }
            write(key) { $0.stopFetch() }
        }
    }

    /// `resetQueries`: drops the data and refetches observed keys from scratch.
    public func reset(_ filter: QueryFilter) {
        for key in keys(matching: filter) {
            guard entries[key] != nil else { continue }
            write(key) { entry in
                entry.stopFetch()
                entry.setValue(nil)
                entry.status = .pending
                entry.error = nil
                entry.updatedAt = nil
                entry.isInvalidated = false
            }
            if let entry = entries[key], entry.observers > 0 { startFetch(key, mode: .initial) }
        }
    }

    /// `fetchNextPage`, ignored while the key is fetching or has no next page.
    public func fetchNextPage(_ key: QueryKey) {
        guard state(key).hasNextPage, entries[key]?.fetchStatus == .idle else { return }
        startFetch(key, mode: .nextPage)
    }

    /// The app came back to the foreground: refetch observed stale keys that
    /// opted into `refetchOnForeground` (docs/12 D3).
    public func refetchOnForeground() {
        for (key, entry) in entries where entry.observers > 0 && entry.options.refetchOnForeground && isStale(entry) {
            if entry.fetchStatus != .idle { continue }
            startFetch(key, mode: entry.value == nil ? .initial : .refetch)
        }
    }

    // MARK: Internals

    enum FetchMode: Sendable {
        case initial
        case refetch
        case nextPage
    }

    private struct Runner {
        let run: @Sendable (FetchMode, (any Sendable)?) async throws -> any Sendable
        let hasNextPage: (any Sendable) -> Bool
        let onReload: (@MainActor @Sendable () -> Void)?
    }

    private struct Entry {
        private(set) var value: (any Sendable)?
        /// Bumped by every write of `value`, so `write` can tell value
        /// readers apart from state readers without comparing values.
        private(set) var valueVersion = 0
        var status = QueryStatus.pending
        var updatedAt: Date?
        var isInvalidated = false
        var fetchStatus = FetchStatus.idle
        var fetchMode: FetchMode?
        var task: Task<Void, Never>?
        var generation = 0
        var runner: Runner?
        var options = QueryOptions()
        var observers = 0
        var gcTask: Task<Void, Never>?
        /// Writes to run again over the refetch in flight's answer.
        var replays: [@MainActor () -> Void] = []
        /// Another refetch to start when the one in flight ends.
        var refetchQueued = false
        /// Bumped by every write of `error`; errors are not `Equatable`.
        private(set) var errorVersion = 0

        var error: (any Error)? {
            get { storedError }
            set {
                if storedError != nil || newValue != nil { errorVersion += 1 }
                storedError = newValue
            }
        }

        private var storedError: (any Error)?

        mutating func setValue(_ newValue: (any Sendable)?) {
            value = newValue
            valueVersion += 1
        }

        mutating func stopFetch() {
            task?.cancel()
            task = nil
            generation += 1
            fetchMode = nil
            fetchStatus = .idle
            replays = []
            refetchQueued = false
        }

        /// Everything `state(_:)` reports besides the value.
        var observedState: ObservedState {
            ObservedState(
                status: status, fetchStatus: fetchStatus, errorVersion: errorVersion,
                updatedAt: updatedAt, isInvalidated: isInvalidated
            )
        }
    }

    private struct ObservedState: Equatable {
        var status: QueryStatus
        var fetchStatus: FetchStatus
        var errorVersion: Int
        var updatedAt: Date?
        var isInvalidated: Bool
    }

    /// What an observer read: one key's value or state, or the set of keys,
    /// so observers of one key are not told about another.
    private enum Marker: Hashable, Sendable {
        case value(QueryKey)
        case state(QueryKey)
        case keySet
    }

    // Every marker key path goes through this one subscript. Separate
    // `{ 0 }` accessors are identical code, which the release link folds into
    // one function. Their key paths then share an identity, so the key path
    // runtime called the key set's path equal to a key's value path (it
    // ignores arguments that only one side has) while hashing them apart,
    // and Observation's access set trapped on the duplicate. With one
    // subscript, equality and hashing both come from the marker argument.
    private nonisolated subscript(observed marker: Marker) -> Int { 0 }

    /// The one way entries change: applies `body` to the key's entry
    /// (creating it) and notifies the observers of what changed.
    private func write(_ key: QueryKey, _ body: (inout Entry) -> Void) {
        let old = entries[key]
        var entry = old ?? Entry()
        body(&entry)
        entries[key] = entry
        if old == nil { withMutation(keyPath: \.[observed: .keySet]) {} }
        if old?.valueVersion != entry.valueVersion { withMutation(keyPath: \.[observed: .value(key)]) {} }
        if old?.observedState != entry.observedState { withMutation(keyPath: \.[observed: .state(key)]) {} }
    }

    private func register(_ key: QueryKey, options: QueryOptions, runner: Runner) {
        write(key) { entry in
            entry.runner = runner
            entry.options = options
            entry.observers += 1
            entry.gcTask?.cancel()
            entry.gcTask = nil
        }
        guard let entry = entries[key], entry.fetchStatus == .idle else { return }
        if entry.value == nil {
            startFetch(key, mode: .initial)
        } else if isStale(entry) {
            startFetch(key, mode: .refetch)
        }
    }

    /// react-query's garbage collection: drops an unobserved entry and
    /// cancels its fetch.
    private func collect(_ key: QueryKey) {
        guard let entry = entries[key], entry.observers == 0 else { return }
        entry.task?.cancel()
        entries[key] = nil
        withMutation(keyPath: \.[observed: .keySet]) {}
        withMutation(keyPath: \.[observed: .value(key)]) {}
        withMutation(keyPath: \.[observed: .state(key)]) {}
    }

    private func isStale(_ entry: Entry) -> Bool {
        guard !entry.isInvalidated, let updatedAt = entry.updatedAt else { return true }
        let age = now().timeIntervalSince(updatedAt)
        let staleSeconds = Double(entry.options.staleTime.components.seconds)
            + Double(entry.options.staleTime.components.attoseconds) / 1e18
        return age >= staleSeconds
    }

    @discardableResult
    private func startFetch(_ key: QueryKey, mode: FetchMode) -> Task<Void, Never>? {
        guard let entry = entries[key], let runner = entry.runner else { return nil }
        #if DEBUG
        StreamPerfSpans.count(mode == .refetch ? "query.refetch" : mode == .nextPage ? "query.nextPage" : "query.initial")
        #endif
        entry.task?.cancel()
        let generation = entry.generation + 1
        let current = entry.value
        let options = entry.options
        let sleep = self.sleep
        let run = runner.run
        let task = Task { [weak self] in
            var failures = 0
            while true {
                do {
                    let value = try await run(mode, current)
                    // A fetch can end well after its cancellation, and the key's next entry counts from zero again.
                    if Task.isCancelled { return }
                    self?.finish(key, generation: generation, result: .success(value))
                    return
                } catch {
                    if Task.isCancelled { return }
                    guard options.retries(after: failures, error: error) else {
                        self?.finish(key, generation: generation, result: .failure(error))
                        return
                    }
                    // react-query's default retryDelay: min(1000 * 2^n, 30000) ms.
                    let delay = min(1000 * (1 << failures), 30_000)
                    failures += 1
                    do { try await sleep(.milliseconds(delay)) } catch { return }
                }
            }
        }
        write(key) { entry in
            entry.generation = generation
            // The new request goes out after every write so far.
            entry.replays = []
            entry.refetchQueued = false
            entry.fetchMode = mode
            entry.fetchStatus = mode == .nextPage ? .fetchingNextPage : .fetching
            entry.task = task
        }
        return task
    }

    private func finish(_ key: QueryKey, generation: Int, result: Result<any Sendable, any Error>) {
        guard let entry = entries[key], entry.generation == generation else { return }
        #if DEBUG
        StreamPerfSpans.count("query.finish")
        #endif
        let updatedAt = now()
        let replays = entry.replays
        let refetchQueued = entry.refetchQueued
        let fetchMode = entry.fetchMode
        write(key) { entry in
            entry.task = nil
            entry.fetchMode = nil
            entry.fetchStatus = .idle
            entry.replays = []
            entry.refetchQueued = false
            switch result {
            case .success(let value):
                if !Self.isEqual(entry.value, value) { entry.setValue(value) }
                entry.status = .success
                entry.error = nil
                entry.updatedAt = updatedAt
                entry.isInvalidated = false
            case .failure(let error):
                entry.status = .error
                entry.error = error
            }
        }
        if case .success = result, fetchMode != .nextPage {
            entry.runner?.onReload?()
        }
        if case .success = result { for replay in replays { replay() } }
        if refetchQueued, let entry = entries[key], entry.observers > 0 { startFetch(key, mode: .refetch) }
    }

    /// Whether a fetched value equals the cached one: both of the same
    /// `Equatable` type and `==`. Values of other types never compare equal.
    private static func isEqual(_ cached: (any Sendable)?, _ fetched: any Sendable) -> Bool {
        guard let cached = cached as? any Equatable else { return false }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("query.equal", span) }
        #endif
        return cached.isEqual(to: fetched)
    }

    /// react-query's infinite behaviour: a refetch reloads as many pages as
    /// were loaded, one after another from the first, recomputing each page
    /// parameter from the fresh pages.
    private nonisolated static func runInfinite<Page: Sendable>(
        _ definition: InfiniteQueryDefinition<Page>,
        mode: FetchMode,
        current: InfiniteData<Page>?
    ) async throws -> InfiniteData<Page> {
        switch mode {
        case .nextPage:
            guard let current, let last = current.pages.last,
                  let param = definition.nextPageParam(last, current.pages) else {
                return current ?? InfiniteData(pages: [], pageParams: [])
            }
            let page = try await definition.fetchPage(param)
            return InfiniteData(pages: current.pages + [page], pageParams: current.pageParams + [param])
        case .initial, .refetch:
            let wanted = max(1, mode == .refetch ? current?.pages.count ?? 1 : 1)
            var pages: [Page] = []
            var params: [Int] = []
            var param: Int? = definition.initialPageParam
            while let next = param, pages.count < wanted {
                try Task.checkCancellation()
                pages.append(try await definition.fetchPage(next))
                params.append(next)
                param = definition.nextPageParam(pages[pages.count - 1], pages)
            }
            return InfiniteData(pages: pages, pageParams: params)
        }
    }
}

private extension Equatable {
    func isEqual(to other: Any) -> Bool {
        (other as? Self) == self
    }
}
