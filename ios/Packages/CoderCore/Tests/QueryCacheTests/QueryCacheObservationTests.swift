import Foundation
import Observation
@testable import QueryCache
import Testing

private final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool { lock.withLock { stored } }
    func set() { lock.withLock { stored = true } }
}

/// Whether `change` notifies an observer of what `read` reads.
@MainActor
private func notifies(_ read: () -> Void, when change: () async -> Void) async -> Bool {
    let fired = Fired()
    withObservationTracking(read) { fired.set() }
    await change()
    return fired.value
}

@MainActor
@Suite("QueryCache observation")
struct QueryCacheObservationTests {
    let listKey = QueryKey.chatList(ChatListParams())
    let otherKey = QueryKey.chatProjects

    /// An infinite query whose pages are `pages[call]` (the last one repeats),
    /// two pages loaded, like the chat list.
    func list(_ log: FetchLog, pages: [[Int]]) -> InfiniteQueryDefinition<[Int]> {
        InfiniteQueryDefinition(
            key: listKey,
            initialPageParam: 0,
            nextPageParam: { _, loaded in loaded.count < 2 ? loaded.count : nil },
            fetchPage: { param in
                try await log.record(param)
                return pages[min(log.count - 1, pages.count - 1)].map { $0 + param }
            }
        )
    }

    func plain(_ log: FetchLog, values: [Int], options: QueryOptions = QueryOptions()) -> QueryDefinition<Int> {
        QueryDefinition(key: otherKey, options: options) {
            try await log.record(0)
            return values[min(log.count - 1, values.count - 1)]
        }
    }

    func loadedList(_ cache: QueryCache, _ log: FetchLog, pages: [[Int]]) async {
        cache.observe(list(log, pages: pages))
        await settle(cache, listKey)
        cache.fetchNextPage(listKey)
        await settle(cache, listKey)
    }

    @Test("Writes, fetches and invalidations of one key do not notify readers of another")
    func otherKeys() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        await loadedList(cache, log, pages: [[1, 2]])
        let readList = { _ = cache.data(self.listKey, as: InfiniteData<[Int]>.self); _ = cache.state(self.listKey) }

        #expect(await !notifies(readList) {
            cache.setData(otherKey, as: Int.self) { _ in 1 }
            cache.observe(plain(FetchLog(), values: [2]))
            await settle(cache, otherKey)
            cache.invalidate(.key(otherKey))
            await settle(cache, otherKey)
        })
        #expect(await notifies(readList) {
            cache.setData(listKey, as: InfiniteData<[Int]>.self) { $0 }
        })
    }

    @Test("A refetch that returns equal pages keeps the value and notifies only state readers")
    func equalRefetch() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        await loadedList(cache, log, pages: [[1, 2]])
        let before = cache.state(listKey).dataUpdatedAt

        #expect(await !notifies({ _ = cache.data(listKey, as: InfiniteData<[Int]>.self) }) {
            await cache.refetch(listKey)
        })
        #expect(log.count == 4)
        #expect(cache.data(listKey, as: InfiniteData<[Int]>.self)?.pages == [[1, 2], [2, 3]])
        #expect(await notifies({ _ = cache.state(listKey) }) { await cache.refetch(listKey) })
        #expect(cache.state(listKey).dataUpdatedAt != before)
    }

    @Test("A refetch that returns different pages notifies value readers")
    func changedRefetch() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        await loadedList(cache, log, pages: [[1, 2], [1, 2], [1, 2], [1, 9]])

        #expect(await notifies({ _ = cache.data(listKey, as: InfiniteData<[Int]>.self) }) {
            await cache.refetch(listKey)
        })
        #expect(cache.data(listKey, as: InfiniteData<[Int]>.self)?.pages == [[1, 2], [2, 10]])
    }

    @Test("Fetch start, next page, error and finish reach state readers")
    func stateTransitions() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        cache.observe(list(log, pages: [[1, 2]]))
        await settle(cache, listKey)
        let readState = { _ = cache.state(self.listKey) }

        #expect(await notifies(readState) { cache.fetchNextPage(listKey) })
        #expect(cache.state(listKey).fetchStatus == .fetchingNextPage)
        #expect(await notifies(readState) { await settle(cache, listKey) })
        #expect(!cache.state(listKey).isFetching)

        log.fail(times: 1)
        #expect(await notifies(readState) { cache.invalidate(.key(listKey)) })
        #expect(cache.state(listKey).fetchStatus == .fetching)
        #expect(await notifies(readState) { await settle(cache, listKey) })
        #expect(cache.state(listKey).status == .error)
        #expect(cache.state(listKey).error != nil)

        #expect(await notifies(readState) { await cache.refetch(listKey) })
        #expect(cache.state(listKey).status == .success)
        #expect(cache.state(listKey).error == nil)
    }

    @Test("A key filter reader learns about keys that appear and keys that are collected")
    func keySet() async {
        let cache = QueryCache(sleep: { _ in })
        let readKeys = { _ = cache.keys(matching: .key(self.otherKey)) }

        let readValue = { _ = cache.data(self.otherKey, as: Int.self) }

        #expect(await notifies(readKeys) {
            cache.observe(plain(FetchLog(), values: [1], options: QueryOptions(gcTime: .zero)))
        })
        await settle(cache, otherKey)
        #expect(await !notifies(readKeys) {
            cache.invalidate(.key(otherKey))
            await settle(cache, otherKey)
        })
        #expect(await notifies(readKeys) {
            cache.release(otherKey)
            await waitUntil { !cache.hasData(otherKey) }
        })
        #expect(cache.keys(matching: .key(otherKey)).isEmpty)
        cache.observe(plain(FetchLog(), values: [1], options: QueryOptions(gcTime: .zero)))
        await settle(cache, otherKey)
        #expect(await notifies(readValue) {
            cache.release(otherKey)
            await waitUntil { !cache.hasData(otherKey) }
        })
    }

    /// Release builds fold identical functions, which once gave the key set's
    /// marker and the per-key markers one key path identity. The key path
    /// runtime then called them equal while hashing them apart, and
    /// Observation's access set trapped the first time one body read many
    /// keys and then the key list.
    @Test("One observer can read many keys and the key list in any order", arguments: [1, 5, 40, 200, 700])
    func manyKeysAndKeyList(count: Int) {
        let cache = QueryCache(sleep: { _ in })
        let keys = (0..<count).map { QueryKey.chatEntity(chatID: "c\($0)") }
        for key in keys { cache.setData(key, as: Int.self) { _ in 1 } }
        for prefix in 0...min(count, 64) {
            withObservationTracking {
                for key in keys.prefix(prefix) {
                    _ = cache.data(key, as: Int.self)
                    _ = cache.state(key)
                }
                _ = cache.keys(matching: QueryFilter { _ in true })
                for key in keys.dropFirst(prefix) { _ = cache.data(key, as: Int.self) }
                _ = cache.keys(matching: QueryFilter { _ in true })
            } onChange: {}
        }
    }
}
