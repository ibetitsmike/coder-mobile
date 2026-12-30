import CoderModels
import CoderTestSupport
import Foundation
@testable import CoderModels
@testable import QueryCache
import Testing

private final class FetchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            let resume = lock.withLock { () -> Bool in
                if released {
                    released = false
                    return true
                }
                self.continuation = continuation
                return false
            }
            if resume { continuation.resume() }
        }
    }

    func release() {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            if let continuation {
                self.continuation = nil
                return continuation
            }
            released = true
            return nil
        }
        continuation?.resume()
    }
}

@MainActor
@Suite("Chat watch handling (docs/06 2.3)")
struct ChatWatchHandlingTests {
    let listKey = QueryKey.chatList(ChatListParams(sources: [.createdByMe]))
    let archivedKey = QueryKey.chatList(ChatListParams(archived: true))

    func seededCache(_ chats: [Chat]) -> QueryCache {
        let cache = QueryCache()
        cache.setData(listKey, as: ChatPages.self) { _ in ChatPages(pages: [chats], pageParams: [0]) }
        return cache
    }

    func firstPage(_ cache: QueryCache, _ key: QueryKey) throws -> [Chat] {
        try #require(cache.data(key, as: ChatPages.self)).pages[0]
    }

    /// The captured watch frames name a throwaway chat; point them at a
    /// cached row so the merge has something to hit.
    func event(_ name: String, chatID: String) throws -> ChatWatchEvent {
        var event = try Fixture.watchEvent(name)
        event.chat.id = chatID
        return event
    }

    func forkEvent(_ chatID: String, waitsForAnswer: Bool) throws -> ChatWatchEvent {
        var event = try Fixture.watchEvent("status_change")
        event.kind = .forkChange
        event.forkChange = ChatWatchEvent.ForkChange(activity: [
            ChatWatchEvent.ForkChange.Update(
                chatID: chatID,
                activity: Chat.ForkChatActivity(waitsForAnswer: waitsForAnswer)
            )
        ])
        return event
    }

    @Test("Fork activity updates cached roots, children and entities")
    func forkActivity() throws {
        var root = try Fixture.chat()
        var child = try Fixture.chat()
        root.id = "root"
        child.id = "child"
        root.children = [child]
        let cache = seededCache([root])
        cache.setData(.chatEntity(chatID: root.id), as: Chat.self) { _ in root }

        cache.applyChatWatchEvent(try forkEvent(root.id, waitsForAnswer: true), activeChatID: nil, hasPRStatusFilter: false)
        #expect(try #require(cache.findChatInListCaches(root.id)).forkActivity?.waitsForAnswer == true)
        #expect(try #require(cache.data(.chatEntity(chatID: root.id), as: Chat.self)).forkActivity?.waitsForAnswer == true)

        cache.applyChatWatchEvent(try forkEvent(child.id, waitsForAnswer: true), activeChatID: nil, hasPRStatusFilter: false)
        #expect(try #require(cache.findChatInListCaches(root.id)).children.first?.forkActivity?.waitsForAnswer == true)
        #expect(cache.data(.chatEntity(chatID: child.id), as: Chat.self) == nil)

        let beforeUnknown = try firstPage(cache, listKey)
        cache.applyChatWatchEvent(try forkEvent("unknown", waitsForAnswer: true), activeChatID: nil, hasPRStatusFilter: false)
        #expect(try firstPage(cache, listKey) == beforeUnknown)
        #expect(cache.data(.chatEntity(chatID: "unknown"), as: Chat.self) == nil)

        cache.applyChatWatchEvent(try forkEvent(root.id, waitsForAnswer: false), activeChatID: nil, hasPRStatusFilter: false)
        #expect(try #require(cache.findChatInListCaches(root.id)).forkActivity?.waitsForAnswer == false)
        #expect(try #require(cache.data(.chatEntity(chatID: root.id), as: Chat.self)).forkActivity?.waitsForAnswer == false)
    }

    @Test("Fork activity invalidates searches only when updates exist")
    func forkActivityInvalidatesSearches() throws {
        let searchKey = QueryKey.chatSearch(q: "root")
        let chat = try Fixture.chat()
        let cache = QueryCache()
        cache.setData(searchKey, as: [Chat].self) { _ in [] }
        cache.applyChatWatchEvent(try forkEvent(chat.id, waitsForAnswer: true), activeChatID: nil, hasPRStatusFilter: false)
        #expect(cache.state(searchKey).isInvalidated)

        let noUpdates: [ChatWatchEvent.ForkChange?] = [
            nil,
            ChatWatchEvent.ForkChange(activity: nil),
            ChatWatchEvent.ForkChange(activity: [])
        ]
        for forkChange in noUpdates {
            var event = try forkEvent(chat.id, waitsForAnswer: true)
            event.forkChange = forkChange
            let emptyCache = QueryCache()
            emptyCache.setData(searchKey, as: [Chat].self) { _ in [] }
            emptyCache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
            #expect(!emptyCache.state(searchKey).isInvalidated)
        }
    }

    @Test("Fork activity updates a cached parent entity only")
    func forkActivityUpdatesCachedParent() throws {
        var root = try Fixture.chat()
        var child = try Fixture.chat()
        root.id = "root"
        child.id = "child"
        root.children = [child]
        var other = try Fixture.chat()
        other.id = "other"
        other.children = []
        let cache = seededCache([root])
        cache.setData(.chatEntity(chatID: root.id), as: Chat.self) { _ in root }
        cache.setData(.chatEntity(chatID: other.id), as: Chat.self) { _ in other }

        for waitsForAnswer in [true, false] {
            cache.applyChatWatchEvent(
                try forkEvent(child.id, waitsForAnswer: waitsForAnswer),
                activeChatID: nil,
                hasPRStatusFilter: false
            )
            let merged = try #require(cache.data(.chatEntity(chatID: root.id), as: Chat.self))
            #expect(merged.children.first?.forkActivity?.waitsForAnswer == waitsForAnswer)
            #expect(try #require(cache.data(.chatEntity(chatID: other.id), as: Chat.self)) == other)
        }
    }

    @Test("Fork activity is replayed over an entity refetch already in flight")
    func forkActivityOverEntityRefetch() async throws {
        var root = try Fixture.chat()
        var child = try Fixture.chat()
        root.id = "root"
        child.id = "child"
        child.forkActivity = Chat.ForkChatActivity(waitsForAnswer: true)
        root.children = [child]
        let cache = QueryCache()
        let entityKey = QueryKey.chatEntity(chatID: root.id)
        cache.setData(entityKey, as: Chat.self) { _ in root }
        let log = FetchLog()
        let gate = FetchGate()
        let fetchedRoot = root
        cache.observe(QueryDefinition(
            key: entityKey,
            options: QueryOptions(staleTime: .seconds(86_400))
        ) {
            try await log.record(0)
            if log.count == 1 { await gate.wait() }
            return fetchedRoot
        })

        cache.invalidate(.key(entityKey))
        await waitForCalls(log, 1)
        cache.applyChatWatchEvent(
            try forkEvent(child.id, waitsForAnswer: false),
            activeChatID: nil,
            hasPRStatusFilter: false
        )
        #expect(try #require(cache.data(entityKey, as: Chat.self)).children.first?.forkActivity?.waitsForAnswer == false)

        gate.release()
        await settle(cache, entityKey)
        #expect(log.count == 1)
        #expect(try #require(cache.data(entityKey, as: Chat.self)).children.first?.forkActivity?.waitsForAnswer == false)

        cache.invalidate(.key(entityKey))
        await settle(cache, entityKey)
        #expect(log.count == 2)
        #expect(try #require(cache.data(entityKey, as: Chat.self)).children.first?.forkActivity?.waitsForAnswer == true)
    }

    @Test("The captured created event prepends a new root chat once")
    func createdPrepends() throws {
        let chats = try Fixture.chats()
        let cache = seededCache(chats)
        let event = try Fixture.watchEvent("created")
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        let page = try firstPage(cache, listKey)
        #expect(page.count == chats.count + 1)
        #expect(page.first?.id == event.chat.id)
        #expect(page.filter { $0.id == event.chat.id }.count == 1)
    }

    @Test("A created root chat is skipped for an archived list key")
    func createdSkipsArchivedList() throws {
        let chats = try Fixture.chats()
        let cache = seededCache(chats)
        cache.setData(archivedKey, as: ChatPages.self) { _ in ChatPages(pages: [chats], pageParams: [0]) }
        let event = try Fixture.watchEvent("created")
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        #expect(try firstPage(cache, archivedKey).count == chats.count)
        #expect(try firstPage(cache, archivedKey).allSatisfy { $0.id != event.chat.id })
        #expect(try firstPage(cache, listKey).first?.id == event.chat.id)
    }

    @Test("A created child joins its loaded parent's children first; an unknown parent drops it")
    func createdChild() throws {
        let chats = try Fixture.chats()
        let cache = seededCache(chats)
        var event = try Fixture.watchEvent("created")
        event.chat.parentChatID = chats[0].id
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        #expect(try firstPage(cache, listKey)[0].children.first?.id == event.chat.id)
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        let children = try firstPage(cache, listKey)[0].children
        #expect(children.filter { $0.id == event.chat.id }.count == 1)

        event.chat.parentChatID = "00000000-0000-0000-0000-000000000000"
        let before = try firstPage(cache, listKey)
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        #expect(try firstPage(cache, listKey) == before)
    }

    @Test("The captured deleted event removes the chat from the open list and archives the entity")
    func deletedArchives() throws {
        let chats = try Fixture.chats()
        let cache = seededCache(chats)
        var entity = chats[0]
        entity.pinOrder = 7
        cache.setData(.chatEntity(chatID: chats[0].id), as: Chat.self) { _ in entity }
        let event = try event("deleted", chatID: chats[0].id)
        cache.applyChatWatchEvent(event, activeChatID: nil, hasPRStatusFilter: false)
        #expect(try firstPage(cache, listKey).allSatisfy { $0.id != chats[0].id })
        let archived = try #require(cache.data(.chatEntity(chatID: chats[0].id), as: Chat.self))
        #expect(archived.archived)
        #expect(archived.pinOrder == 0)
    }

    @Test("The captured status_change merges and sets has_unread unless the chat is active")
    func statusChangeMerges() throws {
        var chats = try Fixture.chats()
        chats[0].hasUnread = false

        let cache = seededCache(chats)
        cache.applyChatWatchEvent(try event("status_change", chatID: chats[0].id), activeChatID: nil, hasPRStatusFilter: false)
        var merged = try #require(cache.findChatInListCaches(chats[0].id))
        #expect(merged.status == .waiting)
        #expect(merged.hasUnread)

        let activeCache = seededCache(chats)
        activeCache.applyChatWatchEvent(
            try event("status_change", chatID: chats[0].id),
            activeChatID: chats[0].id,
            hasPRStatusFilter: false
        )
        merged = try #require(activeCache.findChatInListCaches(chats[0].id))
        #expect(merged.status == .waiting)
        #expect(!merged.hasUnread)
    }

    @Test("clearUnreadForOpenedChat clears the unread dot")
    func clearUnread() throws {
        var chats = try Fixture.chats()
        chats[0].hasUnread = false
        let cache = seededCache(chats)
        cache.applyChatWatchEvent(try event("status_change", chatID: chats[0].id), activeChatID: nil, hasPRStatusFilter: false)
        #expect(try #require(cache.findChatInListCaches(chats[0].id)).hasUnread)
        cache.clearUnreadForOpenedChat(chats[0].id)
        let cleared = try #require(cache.findChatInListCaches(chats[0].id))
        #expect(!cleared.hasUnread)
    }

    @Test("Follow-up refetches follow the event kind and the PR filter")
    func invalidation() async throws {
        var chats = try Fixture.chats()
        chats[0].hasUnread = false
        let seeded = chats
        let cache = seededCache(chats)
        let log = FetchLog()
        cache.observe(InfiniteQueryDefinition(
            key: listKey,
            initialPageParam: 0,
            nextPageParam: { _, _ in nil },
            fetchPage: { _ in
                try await log.record(0)
                return seeded
            }
        ))
        let diffLog = FetchLog()
        let chatID = chats[0].id
        let diffKey = QueryKey.chatDiffContents(chatID: chatID, remoteOrigin: "", gitBranch: "")
        cache.observe(QueryDefinition(key: diffKey) {
            try await diffLog.record(0)
            return ChatDiffContents(chatID: chatID)
        })
        await settle(cache, listKey)
        await settle(cache, diffKey)
        #expect(log.count == 1)
        #expect(diffLog.count == 1)

        // A status_change for a root chat refetches the filtered list.
        cache.applyChatWatchEvent(try event("status_change", chatID: chats[0].id), activeChatID: nil, hasPRStatusFilter: false)
        await settle(cache, listKey)
        #expect(log.count == 2)

        // A title_change does not.
        cache.applyChatWatchEvent(try event("title_change", chatID: chats[0].id), activeChatID: nil, hasPRStatusFilter: false)
        await settle(cache, listKey)
        #expect(log.count == 2)

        // A diff_status_change refetches only with a PR status filter.
        var diff = try event("status_change", chatID: chats[0].id)
        diff.kind = .diffStatusChange
        diff.changedDiffStatus = ChangedDiffStatus(
            ref: DiffStatusRef(remoteOrigin: "https://example.com/repo.git", gitBranch: "main"),
            status: try Fixture.diffStatus("""
            {"chat_id":"\(chats[0].id)","remote_origin":"https://example.com/repo.git","git_branch":"main",\
            "url":"https://example.com/pull/9","pull_request_title":"PR","pull_request_draft":false,\
            "changes_requested":false,"additions":1,"deletions":0,"changed_files":1,"pr_number":9}
            """)
        )
        cache.applyChatWatchEvent(diff, activeChatID: nil, hasPRStatusFilter: false)
        await settle(cache, listKey)
        await settle(cache, diffKey)
        #expect(log.count == 2)
        // It always refetches the chat's diff contents, and only those.
        #expect(diffLog.count == 2)
        cache.applyChatWatchEvent(diff, activeChatID: nil, hasPRStatusFilter: true)
        await settle(cache, listKey)
        #expect(log.count == 3)
    }

    @Test("Opening the watch stream invalidates the lists and the open chat")
    func watchOpen() async throws {
        let chats = try Fixture.chats()
        let cache = seededCache(chats)
        let log = FetchLog()
        cache.observe(InfiniteQueryDefinition(
            key: listKey,
            initialPageParam: 0,
            nextPageParam: { _, _ in nil },
            fetchPage: { _ in
                try await log.record(0)
                return chats
            }
        ))
        let entityLog = FetchLog()
        let entityKey = QueryKey.chatEntity(chatID: chats[0].id)
        cache.observe(QueryDefinition(key: entityKey) {
            try await entityLog.record(0)
            return chats[0]
        })
        let diffLog = FetchLog()
        let diffKey = QueryKey.chatDiffContents(chatID: chats[0].id, remoteOrigin: "o", gitBranch: "b")
        cache.observe(QueryDefinition(key: diffKey) {
            try await diffLog.record(0)
            return ChatDiffContents(chatID: chats[0].id)
        })
        await settle(cache, listKey)
        await settle(cache, entityKey)
        await settle(cache, diffKey)
        #expect(log.count == 1)
        #expect(entityLog.count == 1)
        #expect(diffLog.count == 1)

        cache.applyChatWatchOpen(activeChatID: chats[0].id)
        await settle(cache, listKey)
        await settle(cache, entityKey)
        await settle(cache, diffKey)
        #expect(log.count == 2)
        #expect(entityLog.count == 2)
        #expect(diffLog.count == 2)
    }

    @Test("Filtered-list invalidation is root-only and PR-filter aware")
    func filteredInvalidation() throws {
        let child = try Fixture.chat { $0.parentChatID = "parent-1" }
        for kind in ChatWatchEventKind.knownCases {
            #expect(!shouldInvalidateFilteredChatList(child, eventKind: kind, hasPRStatusFilter: true))
            #expect(!shouldInvalidateFilteredChatList(child, eventKind: kind, hasPRStatusFilter: false))
        }
        let root = try Fixture.chat()
        #expect(shouldInvalidateFilteredChatList(root, eventKind: .statusChange, hasPRStatusFilter: false))
        #expect(shouldInvalidateFilteredChatList(root, eventKind: .projectChange, hasPRStatusFilter: false))
        #expect(!shouldInvalidateFilteredChatList(root, eventKind: .titleChange, hasPRStatusFilter: true))
        #expect(!shouldInvalidateFilteredChatList(root, eventKind: .diffStatusChange, hasPRStatusFilter: false))
        #expect(shouldInvalidateFilteredChatList(root, eventKind: .diffStatusChange, hasPRStatusFilter: true))
    }
}