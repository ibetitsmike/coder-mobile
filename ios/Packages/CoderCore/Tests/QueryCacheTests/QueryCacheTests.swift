import CoderModels
import Foundation
import Synchronization
@testable import QueryCache
import Testing

/// Counts calls and lets a test hold a fetch open until it is released or cancelled.
final class FetchLog: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Int] = []
    private var holding = false
    private var failuresLeft = 0

    var params: [Int] { lock.withLock { calls } }
    var count: Int { params.count }

    func hold(_ value: Bool) { lock.withLock { holding = value } }
    func fail(times: Int) { lock.withLock { failuresLeft = times } }

    func record(_ param: Int) async throws {
        let (hold, fail) = lock.withLock { () -> (Bool, Bool) in
            calls.append(param)
            let fail = failuresLeft > 0
            if fail { failuresLeft -= 1 }
            return (holding, fail)
        }
        if hold { try await Task.sleep(for: .seconds(30)) }
        if fail { throw URLError(.timedOut) }
    }
}

/// Waits until the fetch closures have run `count` times; they start off the main actor.
func waitForCalls(_ log: FetchLog, _ count: Int) async {
    for _ in 0..<2000 where log.count < count {
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@MainActor
func settle(_ cache: QueryCache, _ key: QueryKey) async {
    for _ in 0..<2000 where cache.state(key).isFetching {
        await Task.yield()
    }
}

@MainActor
@Suite("QueryCache")
struct QueryCacheTests {
    let key = QueryKey.chatProjects

    func makeCache(delays: LockedDelays = LockedDelays()) -> QueryCache {
        QueryCache(sleep: { delays.append($0) })
    }

    func plain(_ log: FetchLog, retry: Int = 0) -> QueryDefinition<Int> {
        QueryDefinition(key: key, options: QueryOptions(retry: retry)) {
            try await log.record(0)
            return log.count
        }
    }

    @Test("Observing fetches once and stores the value")
    func observeFetches() async {
        let cache = makeCache()
        let log = FetchLog()
        cache.observe(plain(log))
        #expect(cache.state(key).isLoading)
        await settle(cache, key)
        #expect(cache.data(key, as: Int.self) == 1)
        #expect(cache.state(key).status == .success)
        #expect(log.count == 1)
    }

    @Test("Invalidation refetches observed keys and only marks released ones")
    func invalidation() async {
        let cache = makeCache()
        let log = FetchLog()
        cache.observe(plain(log))
        await settle(cache, key)
        cache.invalidate(.key(key))
        await settle(cache, key)
        #expect(log.count == 2)
        cache.release(key)
        cache.invalidate(.key(key))
        await settle(cache, key)
        #expect(log.count == 2)
        #expect(cache.state(key).isInvalidated)
        // Observing again refetches the stale key.
        cache.observe(plain(log))
        await settle(cache, key)
        #expect(log.count == 3)
        #expect(!cache.state(key).isInvalidated)
    }

    @Test("A released key is dropped after its gcTime unless observed again first")
    func garbageCollection() async throws {
        let cache = makeCache()
        let log = FetchLog()
        let short = QueryDefinition(key: key, options: QueryOptions(gcTime: .milliseconds(50))) {
            try await log.record(0)
            return log.count
        }
        cache.observe(short)
        await settle(cache, key)
        cache.release(key)
        cache.observe(short)
        try await Task.sleep(for: .milliseconds(150))
        #expect(cache.data(key, as: Int.self) != nil)

        cache.release(key)
        #expect(cache.data(key, as: Int.self) != nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!cache.hasData(key))
        #expect(cache.keys(matching: .key(key)).isEmpty)
    }

    @Test("A fetch that outlives its collected entry does not write into the key's next one")
    func lateCancelledFetch() async {
        let cache = makeCache()
        let (gate, open) = AsyncStream<Void>.makeStream()
        var ended = false
        let immediate = QueryOptions(gcTime: .zero)
        cache.observe(QueryDefinition(key: key, options: immediate) {
            // Ignores cancellation, as a server that has already answered does.
            await Task.detached { for await _ in gate { break } }.value
            await MainActor.run { ended = true }
            return 1
        })
        await Task.yield()
        cache.release(key)
        await waitUntil { !cache.keys(matching: .key(key)).contains(key) }
        cache.observe(QueryDefinition(key: key, options: immediate) { 2 })
        await settle(cache, key)
        #expect(cache.data(key, as: Int.self) == 2)

        open.yield()
        while !ended { await Task.yield() }
        for _ in 0..<10 { await Task.yield() }
        #expect(cache.data(key, as: Int.self) == 2)
        #expect(cache.state(key).fetchStatus == .idle)
    }

    @Test("Cancelling refetches drops the in-flight response but keeps first loads")
    func cancelRefetches() async {
        let cache = makeCache()
        let log = FetchLog()
        log.hold(true)
        cache.observe(plain(log))
        await waitForCalls(log, 1)
        cache.cancelRefetches(.key(key))
        #expect(cache.state(key).isLoading)
        log.hold(false)
        cache.invalidate(.key(key))
        // A first load in flight is kept, not restarted.
        #expect(log.count == 1)
        cache.reset(.key(key))
        await settle(cache, key)
        #expect(cache.data(key, as: Int.self) == 2)

        log.hold(true)
        cache.invalidate(.key(key))
        await waitForCalls(log, 3)
        #expect(cache.state(key).fetchStatus == .fetching)
        cache.cancelRefetches(.key(key))
        #expect(cache.state(key).fetchStatus == .idle)
        #expect(cache.data(key, as: Int.self) == 2)
    }

    @Test("setData writes through, creating the entry when needed")
    func setData() async {
        let cache = makeCache()
        cache.setData(.chatEntity(chatID: "a"), as: Int.self) { _ in 7 }
        #expect(cache.data(.chatEntity(chatID: "a"), as: Int.self) == 7)
        #expect(cache.state(.chatEntity(chatID: "a")).status == .success)
        cache.setData(.chatEntity(chatID: "a"), as: Int.self) { _ in nil }
        #expect(cache.data(.chatEntity(chatID: "a"), as: Int.self) == 7)
        cache.updateAll(matching: QueryFilter { _ in true }, as: Int.self) { _, value in value + 1 }
        #expect(cache.data(.chatEntity(chatID: "a"), as: Int.self) == 8)
    }

    @Test("Saved data keeps its date")
    func savedDataKeepsItsDate() {
        let now = Date(timeIntervalSince1970: 2)
        let cache = QueryCache(now: { now }, sleep: { _ in })
        let savedAt = Date(timeIntervalSince1970: 1)
        cache.setData(key, as: Int.self, updatedAt: savedAt) { _ in 7 }
        #expect(cache.state(key).dataUpdatedAt == savedAt)
        cache.setData(key, as: Int.self) { _ in 8 }
        #expect(cache.state(key).dataUpdatedAt == now)
    }

    @Test("Retries back off 1 s, 2 s like react-query and then succeed")
    func retries() async {
        let delays = LockedDelays()
        let cache = makeCache(delays: delays)
        let log = FetchLog()
        log.fail(times: 2)
        cache.observe(plain(log, retry: 3))
        await settle(cache, key)
        #expect(cache.state(key).status == .success)
        #expect(delays.values == [.milliseconds(1000), .milliseconds(2000)])
    }

    @Test("A retry predicate decides from the failure count and the error")
    func retryPredicate() async {
        let delays = LockedDelays()
        let cache = makeCache(delays: delays)
        let log = FetchLog()
        let seen = LockedDelays()
        log.fail(times: 5)
        let options = QueryOptions(retry: 9, shouldRetry: { failureCount, error in
            seen.append(.seconds(failureCount))
            return failureCount < 2 && error is URLError
        })
        cache.observe(QueryDefinition(key: key, options: options) {
            try await log.record(0)
            return log.count
        })
        await settle(cache, key)
        #expect(cache.state(key).status == .error)
        #expect(log.count == 3)
        #expect(seen.values == [.seconds(0), .seconds(1), .seconds(2)])
        #expect(delays.values == [.milliseconds(1000), .milliseconds(2000)])
    }

    @Test("Errors after the last retry keep earlier data")
    func errorKeepsData() async {
        let cache = makeCache()
        let log = FetchLog()
        cache.observe(plain(log))
        await settle(cache, key)
        log.fail(times: 1)
        await cache.refetch(key)
        #expect(cache.state(key).status == .error)
        #expect(cache.data(key, as: Int.self) == 1)
    }

    @Test("retryFailed loads only what failed")
    func retryFailedLoadsOnlyWhatFailed() async {
        let cache = makeCache()
        let failed = FetchLog()
        failed.fail(times: 1)
        let succeeded = FetchLog()
        let otherKey = QueryKey.chatEntity(chatID: "other")
        cache.observe(plain(failed))
        cache.observe(QueryDefinition(key: otherKey, options: QueryOptions(retry: 0)) {
            try await succeeded.record(0)
            return succeeded.count
        })
        await settle(cache, key)
        await settle(cache, otherKey)
        #expect(cache.state(key).error != nil)
        #expect(cache.data(otherKey, as: Int.self) == 1)

        cache.retryFailed()
        await settle(cache, key)
        await settle(cache, otherKey)

        #expect(cache.data(key, as: Int.self) == 2)
        #expect(cache.state(key).error == nil)
        #expect(failed.count == 2)
        #expect(succeeded.count == 1)
    }
}

@MainActor
@Suite("Infinite queries")
struct InfiniteQueryTests {
    let key = QueryKey.chatList(ChatListParams())

    func definition(_ log: FetchLog, pageSizes: [Int]) -> InfiniteQueryDefinition<[Int]> {
        InfiniteQueryDefinition(
            key: key,
            initialPageParam: 0,
            nextPageParam: { lastPage, pages in lastPage.count < 2 ? nil : pages.count + 1 },
            fetchPage: { param in
                try await log.record(param)
                let index = min(log.count - 1, pageSizes.count - 1)
                return Array(repeating: param, count: pageSizes[index])
            }
        )
    }

    @Test("Pages chain through nextPageParam and a refetch reloads every page")
    func pages() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        cache.observe(definition(log, pageSizes: [2, 1, 2, 2]))
        await settle(cache, key)
        #expect(cache.state(key).hasNextPage)
        cache.fetchNextPage(key)
        #expect(cache.state(key).fetchStatus == .fetchingNextPage)
        await settle(cache, key)
        #expect(!cache.state(key).hasNextPage)
        #expect(cache.data(key, as: InfiniteData<[Int]>.self)?.pageParams == [0, 2])
        await cache.refetch(key)
        #expect(log.params == [0, 2, 0, 2])
        #expect(cache.data(key, as: InfiniteData<[Int]>.self)?.pages.count == 2)
    }

    @Test("onReload runs for whole reloads only")
    func onReloadRunsForWholeReloadsOnly() async {
        let cache = QueryCache(sleep: { _ in })
        let log = FetchLog()
        let reloads = Mutex(0)
        let failSecondPage = Mutex(false)
        let pageSizes = [2, 1, 2, 1, 2, 1]
        cache.observe(InfiniteQueryDefinition(
            key: key,
            options: QueryOptions(retry: 0),
            initialPageParam: 0,
            nextPageParam: { lastPage, pages in lastPage.count < 2 ? nil : pages.count + 1 },
            fetchPage: { param in
                try await log.record(param)
                if param == 2, failSecondPage.withLock({ $0 }) {
                    throw URLError(.timedOut)
                }
                let index = min(log.count - 1, pageSizes.count - 1)
                return Array(repeating: param, count: pageSizes[index])
            },
            onReload: { reloads.withLock { $0 += 1 } }
        ))
        await settle(cache, key)
        #expect(reloads.withLock { $0 } == 1)
        cache.fetchNextPage(key)
        await settle(cache, key)
        #expect(reloads.withLock { $0 } == 1)
        await cache.refetch(key)
        #expect(reloads.withLock { $0 } == 2)
        failSecondPage.withLock { $0 = true }
        await cache.refetch(key)
        #expect(cache.state(key).status == .error)
        #expect(reloads.withLock { $0 } == 2)
    }

    @Test("Offsets and next page follow the sidebar list (queries/chats.ts:1336-1352)")
    func offsets() {
        #expect(ChatListParams.offset(forPageParam: 0) == 0)
        #expect(ChatListParams.offset(forPageParam: 2) == 50)
        #expect(ChatListParams.offset(forPageParam: 3) == 100)
    }
}

final class LockedDelays: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Duration] = []
    var values: [Duration] { lock.withLock { stored } }
    func append(_ value: Duration) { lock.withLock { stored.append(value) } }
}

@Suite("Chat list params (queries/chats.ts:1279-1321)")
struct ChatListParamsTests {
    @Test("The default sidebar list sends archived:false source:created_by_me")
    func defaultQuery() {
        let params = ChatListParams(sources: [.createdByMe])
        #expect(params.queryString == "archived:false source:created_by_me")
    }

    @Test("Filters are canonicalized and running expands to interrupting")
    func filtered() {
        let params = ChatListParams(
            archived: true,
            prStatuses: [.merged, .draft],
            chatStatus: .unread,
            statuses: [.running, .error],
            sources: [.sharedWithMe, .createdByMe]
        )
        #expect(params == ChatListParams(archived: true, prStatuses: [.draft, .merged], chatStatus: .unread, statuses: [.error, .running], sources: [.createdByMe, .sharedWithMe]))
        #expect(params.queryString == "archived:true pr_status:draft,merged has_unread:true status:error,running,interrupting source:created_by_me,shared_with_me")
    }

    @Test("Selecting every status sends no status term")
    func allStatuses() {
        let params = ChatListParams(statuses: ChatStatus.filterOrder)
        #expect(params.queryString == "archived:false")
    }
}
