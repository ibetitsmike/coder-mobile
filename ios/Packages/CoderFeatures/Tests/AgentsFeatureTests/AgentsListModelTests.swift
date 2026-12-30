import AgentsFeature
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import Testing

@MainActor
@Suite("Agents list filters and watch (docs/06 sections 2.3 and 4.1)")
struct AgentsListModelTests {
    /// A model over fixture closures, no network. The watch stream never
    /// yields, so filters can be tested in isolation.
    private func makeListModel(
        chats: [Chat] = [],
        watch: @escaping @Sendable () -> AsyncStream<RealtimeEvent> = { AsyncStream { _ in } },
        chatFetch: (@Sendable () -> [Chat])? = nil
    ) -> AgentsListModel {
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [[
                "id": "m1",
                "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
                "ai_provider_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
                "model": "claude-sonnet",
                "display_name": "Sonnet",
                "enabled": true,
                "is_default": true,
                "context_limit": 200_000,
                "compression_threshold": 75,
                "created_at": "2026-06-01T00:00:00Z",
                "updated_at": "2026-06-01T00:00:00Z",
            ]],
            "providers": [],
            "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { _, _ in chatFetch.map { $0() } ?? chats },
            projects: { [] },
            organizations: { [makeOrganization()] },
            models: { _ in models },
            watch: watch
        )
        return AgentsListModel(
            cache: QueryCache(),
            service: service,
            currentUserID: "me",
            clock: { parseStamp("2026-06-15T12:00:00Z") }
        )
    }

    // MARK: Quick filters (docs/12 D8)

    @Test("Unread quick filter maps onto the unread read filter")
    func unreadQuickFilter() {
        let model = makeListModel()
        model.selectQuickFilter(.unread)
        #expect(model.params.status == .unread)
        #expect(model.params.sources == [.createdByMe])
        #expect(model.params.archived == false)
        #expect(model.quickFilter == .unread)
    }

    @Test("Open PR quick filter selects the open PR status")
    func openPRQuickFilter() {
        let model = makeListModel()
        model.selectQuickFilter(.openPR)
        #expect(model.params.prStatuses == [.open])
        #expect(model.quickFilter == .openPR)
    }

    @Test("Working quick filter selects the running status")
    func workingQuickFilter() {
        let model = makeListModel()
        model.selectQuickFilter(.working)
        #expect(model.params.statuses == [.running])
        #expect(model.quickFilter == .working)
    }

    @Test("Quick filters keep the archive status")
    func quickFiltersKeepArchived() {
        let model = makeListModel()
        model.setArchived(true)
        model.selectQuickFilter(.unread)
        #expect(model.params.archived == true)
        model.selectQuickFilter(.openPR)
        #expect(model.params.archived == true)
        model.selectQuickFilter(.working)
        #expect(model.params.archived == true)
        model.selectQuickFilter(.all)
        #expect(model.params.archived == true)
    }

    @Test("A custom combination matches no quick filter segment")
    func customCombinationMatchesNoSegment() {
        let model = makeListModel()
        model.selectQuickFilter(.openPR)
        #expect(model.quickFilter == .openPR)
        model.setUnread(true)
        #expect(model.quickFilter == nil)
    }

    // MARK: Chat status filter (docs/06 section 4.1)

    @Test("Unchecking the last selected status re-selects all and stores no filter")
    func uncheckingLastStatusReselectsAll() {
        let model = makeListModel()
        #expect(model.selectedStatuses == ChatStatus.filterOrder)
        model.setChatStatus(.running, selected: false)
        #expect(model.params.statuses == [.requiresAction, .error, .waiting, .paused])
        model.setChatStatus(.requiresAction, selected: false)
        model.setChatStatus(.error, selected: false)
        model.setChatStatus(.waiting, selected: false)
        #expect(model.params.statuses == [.paused])
        model.setChatStatus(.paused, selected: false)
        #expect(model.params.statuses == [])
        #expect(model.selectedStatuses == ChatStatus.filterOrder)
    }

    // MARK: Source filter (docs/06 section 4.1)

    @Test("Unchecking the last source resets to Created by me")
    func uncheckingLastSourceResetsToDefault() {
        let model = makeListModel()
        #expect(model.params.sources == [.createdByMe])
        model.setSource(.sharedWithMe, selected: true)
        #expect(model.params.sources == [.createdByMe, .sharedWithMe])
        model.setSource(.createdByMe, selected: false)
        #expect(model.params.sources == [.sharedWithMe])
        model.setSource(.sharedWithMe, selected: false)
        #expect(model.params.sources == AgentsListModel.defaultParams.sources)
        #expect(!model.hasResultFilters)
    }

    // MARK: Filter count and resets (docs/06 section 4.1)

    @Test("filterCount counts PR status, chat status, source, unread and archived")
    func filterCountCountsModifiedFilters() {
        let model = makeListModel()
        #expect(model.filterCount == 0)
        #expect(!model.hasResultFilters)

        model.setPRStatus(.open, selected: true)
        #expect(model.filterCount == 1)
        #expect(model.hasResultFilters)

        model.setUnread(true)
        #expect(model.filterCount == 2)

        model.setChatStatus(.paused, selected: false)
        #expect(model.filterCount == 3)

        model.setSource(.sharedWithMe, selected: true)
        #expect(model.filterCount == 4)

        model.setArchived(true)
        #expect(model.filterCount == 5)
    }

    @Test("The archive segment alone counts as one modified filter")
    func archiveAloneCounts() {
        let model = makeListModel()
        model.setArchived(true)
        #expect(model.filterCount == 1)
        #expect(!model.hasResultFilters)
    }

    @Test("Reset filters returns to the defaults and keeps the group-by")
    func resetFiltersKeepsGroupBy() {
        let model = makeListModel()
        model.groupBy = .chatStatus
        model.setPRStatus(.open, selected: true)
        model.setArchived(true)
        model.resetFilters()
        #expect(model.params == AgentsListModel.defaultParams)
        #expect(model.groupBy == .chatStatus)
    }

    @Test("Clear filters keeps the archive status and the group-by")
    func clearResultFiltersKeepsArchived() {
        let model = makeListModel()
        model.groupBy = .chatStatus
        model.setArchived(true)
        model.setPRStatus(.open, selected: true)
        model.setUnread(true)
        model.setSource(.sharedWithMe, selected: true)
        #expect(model.hasResultFilters)
        model.clearResultFilters()
        #expect(model.params == ChatListParams(archived: true, sources: [.createdByMe]))
        #expect(model.groupBy == .chatStatus)
        #expect(!model.hasResultFilters)
    }

    // MARK: Conversation on screen

    @Test("A chat left open under another tab takes the unread dot, and clears it on return")
    func hiddenChatTakesUnread() {
        let model = makeListModel()
        var chat = makeChat(id: "c1", status: "running", updatedAt: "2026-06-15T12:00:00Z")
        chat.hasUnread = false
        model.cache.setData(.chatList(model.params), as: ChatPages.self) { _ in ChatPages(pages: [[chat]], pageParams: [0]) }
        let statusChange = decodeFixture(ChatWatchEvent.self, [
            "kind": "status_change",
            "chat": chatObject(id: "c1", status: "waiting", updatedAt: "2026-06-15T12:00:01Z"),
        ] as [String: Any])

        model.showChat("c1")
        model.cache.applyChatWatchEvent(statusChange, activeChatID: model.activeChatID, hasPRStatusFilter: false)
        #expect(model.cache.findChatInListCaches("c1")?.hasUnread == false)

        model.showChat(nil)
        #expect(model.activeChatID == nil)
        model.cache.applyChatWatchEvent(statusChange, activeChatID: model.activeChatID, hasPRStatusFilter: false)
        #expect(model.cache.findChatInListCaches("c1")?.hasUnread == true)

        model.showChat("c1")
        #expect(model.cache.findChatInListCaches("c1")?.hasUnread == false)
    }

    @Test("Leaving a chat keeps the server's read state: unread until its stream connects, then read")
    func backOutBeforeStreamKeepsUnread() async throws {
        // The server marks a chat read only when its stream connects or
        // closes (`exp_chats.go:4076-4081`).
        final class Server: @unchecked Sendable {
            var unread: Set<String> = ["c1", "c2"]
            func chats() -> [Chat] {
                [("c1", "11:00"), ("c2", "10:00")].map { id, time in
                    makeChat(id: id, updatedAt: "2026-06-15T\(time):00Z", extra: ["has_unread": unread.contains(id)])
                }
            }
        }
        let server = Server()
        let model = makeListModel(chatFetch: { server.chats() })
        model.selectQuickFilter(.unread)
        model.start()
        func unreadList(_ expected: [String]) async throws {
            for _ in 0..<100 where model.chats?.map(\.id) != expected { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.chats?.map(\.id) == expected)
        }
        try await unreadList(["c1", "c2"])

        // (a) Back out before the page loads: no stream, so still unread,
        // also after the lists reread the server.
        model.showChat("c1")
        try await Task.sleep(for: .milliseconds(100))
        model.showChat(nil)
        #expect(model.cache.findChatInListCaches("c1")?.hasUnread == true)
        try await unreadList(["c1", "c2"])

        // (b) Open, the stream connects and the server reads the chat.
        model.showChat("c1")
        model.chatStream("c1", isOpen: true)
        server.unread.remove("c1")
        model.chatStream("c1", isOpen: false)
        model.showChat(nil)
        try await unreadList(["c2"])

        // A chat whose stream is still open under a pushed chat reads as
        // read when it is shown again and left before its stream closes.
        model.showChat("c2")
        model.chatStream("c2", isOpen: true)
        server.unread.remove("c2")
        model.showChat("pushed")
        model.showChat("c2")
        model.showChat(nil)
        #expect(model.cache.findChatInListCaches("c2")?.hasUnread == false)
        model.chatStream("c2", isOpen: false)
        try await unreadList([])
    }

    // MARK: Watch stream (docs/06 section 2.3)

    @Test("A status_change frame updates the cached chat")
    func watchFrameUpdatesCachedChatStatus() async throws {
        let base = parseStamp("2026-06-15T12:00:00Z")
        let waitingChat = makeChat(id: "watched", status: "waiting", updatedAt: stamp(base))
        let runningChat = makeChat(id: "watched", status: "running", updatedAt: stamp(base.addingTimeInterval(1)))

        // The first fetch returns the chat still waiting; later fetches return
        // the new server state, as they would after a real status change, so
        // refetches never undo the event.
        final class FetchCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int {
                lock.lock()
                defer { lock.unlock() }
                count += 1
                return count
            }
        }
        final class WatchBox: @unchecked Sendable {
            var continuation: AsyncStream<RealtimeEvent>.Continuation?
        }
        let counter = FetchCounter()
        let box = WatchBox()
        let model = makeListModel(
            chats: [waitingChat],
            watch: { AsyncStream { continuation in box.continuation = continuation } },
            chatFetch: { counter.next() == 1 ? [waitingChat] : [runningChat] }
        )
        model.start()
        // Wait for the first (and so far only) fetch to land.
        for _ in 0..<100 where model.chats == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.chats?.first?.status == .waiting)

        for _ in 0..<100 where box.continuation == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let continuation = try #require(box.continuation)

        continuation.yield(.open)
        let event: [String: Any] = [
            "kind": "status_change",
            "chat": chatObject(id: "watched", status: "running", updatedAt: stamp(base.addingTimeInterval(1))),
        ]
        let frame = String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self)
        continuation.yield(.frame(.text(frame)))

        // Give the watch task and any resulting refetches time to settle.
        for _ in 0..<50 where model.chats?.first?.status != .running {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.chats?.first?.status == .running)
    }

    @Test("Fork activity frames notify cached list chats only")
    func forkActivityFrameCallsOnActivity() async throws {
        let updatedAt = "2026-06-15T12:00:00Z"
        let chat = makeChat(id: "c1", status: "running", updatedAt: updatedAt)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeListModel(chats: [chat], watch: { stream })
        var activities: [Chat] = []
        var watchEvents: [ChatWatchEvent] = []
        model.onActivity = { activities.append($0) }
        model.onWatchEvent = { watchEvents.append($0) }
        model.start()
        for _ in 0..<100 where model.chats == nil { try await Task.sleep(for: .milliseconds(10)) }
        continuation.yield(.open)
        let event: [String: Any] = [
            "kind": "fork_change",
            "chat": chatObject(id: "c1", status: "running", updatedAt: updatedAt),
            "fork_change": ["activity": [
                ["chat_id": "c1", "activity": ["waits_for_answer": true]],
                ["chat_id": "unknown", "activity": ["waits_for_answer": true]],
            ]],
        ]
        let frame = String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self)
        continuation.yield(.frame(.text(frame)))
        for _ in 0..<100 where activities.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(activities.count == 1)
        #expect(activities.first?.id == "c1")
        #expect(activities.first?.forkActivity?.waitsForAnswer == true)
        #expect(watchEvents.isEmpty)
    }

    @Test("A watch that opens again reports it, the first opening does not")
    @MainActor
    func watchReconnect() async throws {
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeListModel(chats: [], watch: { stream })
        var reconnects = 0
        model.onWatchReconnect = { reconnects += 1 }
        model.start()
        continuation.yield(.open)
        for _ in 0..<2 {
            continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 0, retryingAt: .now)))
            continuation.yield(.open)
        }
        for _ in 0..<100 where reconnects < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(reconnects == 2)
    }

    @Test("A reconnect loads again what failed")
    func aReconnectLoadsAgainWhatFailed() async throws {
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeListModel(chats: [], watch: { stream })
        final class FetchCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int {
                lock.lock()
                defer { lock.unlock() }
                count += 1
                return count
            }
        }
        let counter = FetchCounter()
        let preferences = UserPreferenceSettings(
            thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
            agentChatSendShortcut: .enter
        )
        model.cache.observe(QueryDefinition(key: .preferenceSettings, options: QueryOptions(retry: 0)) {
            if counter.next() == 1 { throw URLError(.timedOut) }
            return preferences
        })
        model.start()
        for _ in 0..<100 where model.cache.state(.preferenceSettings).error == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.cache.state(.preferenceSettings).error != nil)

        continuation.yield(.open)
        continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 0, retryingAt: .now)))
        continuation.yield(.open)

        for _ in 0..<100 where !model.cache.hasData(.preferenceSettings) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.cache.hasData(.preferenceSettings))
    }
}
