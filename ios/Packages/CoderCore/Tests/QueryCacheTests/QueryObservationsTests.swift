import Foundation
@testable import QueryCache
import Testing

@MainActor
@Suite("QueryObservations")
struct QueryObservationsTests {
    let key = QueryKey.chatProjects

    func plain(_ log: FetchLog) -> QueryDefinition<Int> {
        QueryDefinition(key: key) {
            try await log.record(0)
            return log.count
        }
    }

    @Test("A key observed twice is released by one releaseAll, so invalidation no longer refetches it")
    func observeOnceReleaseAll() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        let queries = QueryObservations(cache: cache)
        queries.observe(plain(log))
        await settle(cache, key)
        queries.observe(plain(log))
        queries.releaseAll()
        cache.invalidate(.key(key))
        await settle(cache, key)
        #expect(log.count == 1)
        #expect(cache.state(key).isInvalidated)
    }

    @Test("Going away releases what it observed")
    func deinitReleases() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        do {
            let queries = QueryObservations(cache: cache)
            queries.observe(plain(log))
            await settle(cache, key)
        }
        cache.invalidate(.key(key))
        await settle(cache, key)
        #expect(log.count == 1)
    }
}
