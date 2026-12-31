/// The queries one screen observes: each key at most once, released together
/// when the screen stops or goes away, as a web component's queries end
/// with its unmount.
@MainActor
public final class QueryObservations {
    private let cache: QueryCache
    private var keys: Set<QueryKey> = []

    public init(cache: QueryCache) {
        self.cache = cache
    }

    isolated deinit {
        releaseAll()
    }

    public func observe<Value: Sendable>(_ definition: QueryDefinition<Value>) {
        guard keys.insert(definition.key).inserted else { return }
        cache.observe(definition)
    }

    public func observe<Page: Sendable>(_ definition: InfiniteQueryDefinition<Page>) {
        guard keys.insert(definition.key).inserted else { return }
        cache.observe(definition)
    }

    public func release(_ key: QueryKey) {
        guard keys.remove(key) != nil else { return }
        cache.release(key)
    }

    public func releaseAll() {
        for key in keys { cache.release(key) }
        keys = []
    }
}

extension QueryCache {
    /// Observes what `register` adds until the calling task is cancelled.
    public func observeUntilCancelled(_ register: (QueryObservations) async -> Void) async {
        let queries = QueryObservations(cache: self)
        defer { queries.releaseAll() }
        await register(queries)
        await waitUntilCancelled()
    }

    /// Observes one query until the calling task is cancelled.
    public func observeUntilCancelled<Value: Sendable>(_ definition: QueryDefinition<Value>) async {
        await observeUntilCancelled { $0.observe(definition) }
    }
}
