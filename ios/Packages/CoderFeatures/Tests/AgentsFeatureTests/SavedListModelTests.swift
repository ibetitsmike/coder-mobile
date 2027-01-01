import AgentsFeature
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import Synchronization
import Testing

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func record() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        self.stream = stream
        self.continuation = continuation
    }

    func wait() async {
        for await _ in stream {}
    }

    func open() { continuation.finish() }
}

@MainActor
@Suite struct SavedListModelTests {
    private func chat(_ id: String) -> Chat {
        makeChat(id: id, updatedAt: "2026-06-15T11:00:00Z")
    }

    private func makeModel(
        chats: @escaping @Sendable () async throws -> [Chat],
        archived: [Chat]? = nil,
        savedList: SavedChatList?,
        watch: @escaping @Sendable () -> AsyncStream<RealtimeEvent> = { AsyncStream { _ in } }
    ) -> AgentsListModel {
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { params, _ in if params.archived, let archived { archived } else { try await chats() } },
            projects: { [] },
            organizations: { [] },
            models: { _ in models },
            watch: watch
        )
        return AgentsListModel(
            cache: QueryCache(sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { parseStamp("2026-06-15T12:00:00Z") },
            savedList: { savedList }
        )
    }

    private func disconnected(_ isUnreachable: Bool = false) -> RealtimeEvent {
        .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 0, retryingAt: .now, isUnreachable: isUnreachable))
    }

    private func waitFor(_ condition: @escaping () async -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(5)
        while Date.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await condition())
    }

    @Test func theSavedListShowsBeforeTheAnswer() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b")
        let list = SavedChatList(copies: copies)
        await list.savePage([a, b])
        let confirmedAt = try #require(await copies.read("chats")).confirmedAt
        let gate = Gate()
        defer { gate.open() }
        let model = makeModel(chats: {
            await gate.wait()
            return [a, b]
        }, savedList: list)
        model.start()
        try await waitFor { model.isListSaved && model.chats?.map(\.id) == ["a", "b"] }
        #expect(model.listConfirmedAt == confirmedAt)
    }

    @Test func theAnswerReplacesTheSavedList() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b"), c = chat("c")
        let initial = SavedChatList(copies: copies)
        await initial.savePage([a, b])
        let list = SavedChatList(copies: copies)
        let gate = Gate()
        let model = makeModel(chats: {
            await gate.wait()
            return [c]
        }, savedList: list)
        model.start()
        try await waitFor { model.isListSaved && model.chats?.map(\.id) == ["a", "b"] }
        gate.open()
        try await waitFor {
            let stored = try? await readChats(copies, "chats")
            return model.chats?.map(\.id) == ["c"] && !model.isListSaved
                && model.listConfirmedAt == model.clock() && stored?.map(\.id) == ["c"]
        }
    }

    @Test func aFilterShowsConfirmedRows() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b"), z = chat("z")
        let list = SavedChatList(copies: copies)
        await list.savePage([a, b])
        let gate = Gate()
        defer { gate.open() }
        let calls = Calls()
        let model = makeModel(chats: {
            calls.record()
            if calls.value == 1 {
                await gate.wait()
                return [a, b]
            }
            return [z]
        }, savedList: list)
        model.start()
        try await waitFor { model.isListSaved && model.chats?.map(\.id) == ["a", "b"] }
        #expect(model.showsSavedRows)
        #expect(model.isStale)
        model.setParams(ChatListParams(archived: true, sources: [.createdByMe]))
        try await waitFor { model.chats?.map(\.id) == ["z"] }
        #expect(model.isListSaved)
        #expect(!model.showsSavedRows)
        #expect(!model.isStale)
    }

    @Test func aFailedRequestKeepsTheSavedList() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b")
        let list = SavedChatList(copies: copies)
        await list.savePage([a, b])
        let calls = Calls()
        let model = makeModel(chats: {
            calls.record()
            throw URLError(.notConnectedToInternet)
        }, savedList: list)
        model.start()
        try await waitFor { model.isListSaved && calls.value > 0 }
        #expect(model.chats?.map(\.id) == ["a", "b"])
        #expect(model.isListSaved)
    }

    @Test func aStartWithoutAConnectionKnowsTheCopies() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a")
        let list = SavedChatList(copies: copies)
        await list.savePage([a])
        _ = await copies.write("chat:a", Data("x".utf8))
        await copies.close().value
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: {
            throw URLError(.notConnectedToInternet)
        }, savedList: list, watch: { stream })
        model.start()
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline }
        try await Task.sleep(for: .milliseconds(50))
        copies.open()
        try await waitFor { model.chats?.map(\.id) == ["a"] }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.isMissing(a))
    }

    // The answer about the copies used to arrive after the rows and empty them. The delays hit the moment in which the list is read.
    @Test func theCopiesAreKnownWhenTheLossComesFirst() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rows = (0..<300).map { chat("c\($0)") }
        let list = SavedChatList(copies: copies)
        await list.savePage(rows)
        _ = await copies.write("chat:c0", Data("x".utf8))
        await list.opened(rows[0])
        for delay in stride(from: 8_000, to: 20_000, by: 100) {
            let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
            let model = makeModel(chats: {
                throw URLError(.notConnectedToInternet)
            }, savedList: list, watch: { stream })
            model.start()
            try await Task.sleep(for: .microseconds(delay))
            continuation.yield(disconnected(true))
            try await waitFor { model.isOffline && model.chats?.count == rows.count }
            try await Task.sleep(for: .milliseconds(15))
            #expect(!model.isMissing(rows[0]))
        }
    }

    @Test func aLateCopyDoesNotReplaceTheAnswer() async throws {
        let (copies, folder) = try makeCopies(opens: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b"), c = chat("c")
        copies.open()
        let initial = SavedChatList(copies: copies)
        await initial.savePage([a, b])
        let close = copies.close()
        await close.value
        let list = SavedChatList(copies: copies)
        let model = makeModel(chats: { [c] }, savedList: list)
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["c"] }
        copies.open()
        _ = await list.load()
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.chats?.map(\.id) == ["c"])
        #expect(!model.isListSaved)
    }

    @Test func aFilteredListIsNotSaved() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = SavedChatList(copies: copies)
        let model = makeModel(chats: { [c = chat("c")] in [c] }, archived: [chat("z")], savedList: list)
        model.setParams(ChatListParams(archived: true, sources: [.createdByMe]))
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["z"] }
        try await waitFor { (try? await readChats(copies, "chats")) != nil }
        #expect(try await readChats(copies, "chats")?.map(\.id) == ["c"])
    }

    @Test func withoutAStoreNothingIsSaved() async throws {
        let a = chat("a")
        let model = makeModel(chats: { [a] }, savedList: nil)
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["a"] }
        #expect(!model.isListSaved)
    }

    @Test func unreachableGivesOfflineAndOpenEndsIt() async throws {
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [] }, savedList: nil, watch: { stream })
        model.start()
        try await waitFor { model.chats != nil }
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline }
        continuation.yield(.open)
        try await waitFor { !model.isOffline && model.isWatchConnected == true }
    }

    @Test func aDroppedOpenSocketIsNotOffline() async throws {
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [] }, savedList: nil, watch: { stream })
        model.start()
        continuation.yield(.open)
        continuation.yield(disconnected())
        try await waitFor { model.isWatchConnected == false }
        #expect(!model.isOffline)
    }

    @Test func anHTTPAnswerEndsOffline() async throws {
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [] }, savedList: nil, watch: { stream })
        model.start()
        try await waitFor { model.chats != nil }
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline }
        continuation.yield(disconnected())
        try await waitFor { !model.isOffline }
    }

    @Test func aLossNoticedAfterSleepKeepsTheLeavingTime() async throws {
        let leaving = Date.now.addingTimeInterval(-5 * 60 * 60)
        let clock = Mutex(leaving)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let listed = chat("a")
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { _, _ in [listed] },
            projects: { [] },
            organizations: { [] },
            models: { _ in models },
            watch: { stream }
        )
        let model = AgentsListModel(
            cache: QueryCache(sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { clock.withLock { $0 } }
        )
        model.start()
        continuation.yield(.open)
        try await waitFor { model.listConfirmedAt != nil && model.isWatchConnected == true }
        model.setInFront(false)
        let returned = leaving.addingTimeInterval(4 * 60 * 60)
        clock.withLock { $0 = returned }
        model.setInFront(true)
        continuation.yield(disconnected())
        try await waitFor { model.isWatchConnected == false }
        let confirmed = try #require(model.listConfirmedAt)
        #expect(abs(confirmed.timeIntervalSince(leaving)) < 1)
        #expect(Date.now.timeIntervalSince(confirmed) >= 0)
        #expect(Date.now.timeIntervalSince(confirmed) < 30 * 24 * 60 * 60)
    }

    @Test func theServerHeardAfterTheReturnCounts() async throws {
        let leaving = Date.now.addingTimeInterval(-5 * 60 * 60)
        let clock = Mutex(leaving)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let listed = chat("a")
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { _, _ in [listed] },
            projects: { [] },
            organizations: { [] },
            models: { _ in models },
            watch: { stream }
        )
        let model = AgentsListModel(
            cache: QueryCache(sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { clock.withLock { $0 } }
        )
        model.start()
        continuation.yield(.open)
        try await waitFor { model.listConfirmedAt != nil && model.isWatchConnected == true }
        model.setInFront(false)
        let returned = leaving.addingTimeInterval(4 * 60 * 60)
        clock.withLock { $0 = returned }
        model.setInFront(true)
        let event: [String: Any] = [
            "kind": "status_change",
            "chat": chatObject(id: "a", updatedAt: stamp(Date.now)),
        ]
        let frame = String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self)
        continuation.yield(.frame(.text(frame)))
        continuation.yield(disconnected())
        try await waitFor { model.isWatchConnected == false }
        let confirmed = try #require(model.listConfirmedAt)
        #expect(abs(confirmed.timeIntervalSince(returned)) < 1)
        #expect(Date.now.timeIntervalSince(confirmed) >= 0)
        #expect(Date.now.timeIntervalSince(confirmed) < 30 * 24 * 60 * 60)
    }

    @Test func aListAnswerEndsOffline() async throws {
        let gate = Gate()
        defer { gate.open() }
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: {
            await gate.wait()
            return []
        }, savedList: nil, watch: { stream })
        model.start()
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline }
        gate.open()
        try await waitFor { model.chats != nil && !model.isOffline }
    }

    @Test func offlineRefreshesKeptChatIDs() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a")
        let list = SavedChatList(copies: copies)
        await list.savePage([a])
        let gate = Gate()
        defer { gate.open() }
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: {
            await gate.wait()
            return [a]
        }, savedList: list, watch: { stream })
        model.start()
        try await waitFor { model.isListSaved && model.chats?.map(\.id) == ["a"] }
        _ = await copies.write("chat:a", Data("x".utf8))
        gate.open()
        try await waitFor { !model.isListSaved }
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline && model.keptChatIDs.contains("a") }
    }

    @Test func savedListTimeAndSearchStateFollowTheList() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b")
        let list = SavedChatList(copies: copies)
        await list.savePage([a, b])
        _ = await copies.write("chat:a", Data("x".utf8))
        let confirmedAt = try #require(await copies.read("chats")).confirmedAt
        let gate = Gate()
        defer { gate.open() }
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: {
            await gate.wait()
            return [a, b]
        }, savedList: list, watch: { stream })
        model.start()
        try await waitFor { model.isListSaved && model.chats != nil }
        #expect(model.shownConfirmedAt(in: nil) == confirmedAt)
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline }
        let search = ChatSearchModel(list: model)
        #expect(search.isOffline == model.isOffline && model.isOffline)
        #expect(search.isMissing(a) == model.isMissing(a) && !search.isMissing(a))
        #expect(search.isMissing(b) == model.isMissing(b) && search.isMissing(b))
    }

    @Test func shownConfirmedAtUsesFilteredListTime() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), z = chat("z")
        let list = SavedChatList(copies: copies)
        await list.savePage([a])
        let saved = try #require(await copies.read("chats"))
        let confirmedAt = Date.now.addingTimeInterval(-60)
        _ = await copies.write("chats", saved.data, confirmedAt: confirmedAt)
        let model = makeModel(chats: { [z] }, savedList: list)
        model.setParams(ChatListParams(archived: true, sources: [.createdByMe]))
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["z"] && model.listState.dataUpdatedAt != nil }
        #expect(model.shownConfirmedAt(in: nil) != nil)
        #expect(model.shownConfirmedAt(in: nil) != confirmedAt)
    }

    @Test func savedRowsStayUnconfirmedWhenALaterPageFails() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = (0..<ChatListParams.pageLimit).map { chat("first\($0)") }
        let second = (0..<ChatListParams.pageLimit).map { chat("second\($0)") }
        let old = chat("old")
        _ = await copies.write("chat:old", Data("x".utf8))
        let list = SavedChatList(copies: copies)
        await list.savePage(first)
        await list.opened(old)
        let failSecondPage = Mutex(false)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { _, offset in
                if offset == ChatListParams.pageLimit, failSecondPage.withLock({ $0 }) {
                    throw URLError(.notConnectedToInternet)
                }
                return offset == 0 ? first : second
            },
            projects: { [] },
            organizations: { [] },
            models: { _ in models },
            watch: { stream }
        )
        let model = AgentsListModel(
            cache: QueryCache(sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { parseStamp("2026-06-15T12:00:00Z") },
            savedList: { list }
        )
        model.start()
        try await waitFor {
            model.chats?.count == ChatListParams.pageLimit && !model.isListSaved
        }
        model.loadMore()
        try await waitFor { model.chats?.count == 2 * ChatListParams.pageLimit }
        continuation.yield(disconnected(true))
        try await waitFor {
            model.isOffline && model.isListSaved
                && model.chats?.contains(where: { $0.id == old.id }) == true
        }
        failSecondPage.withLock { $0 = true }
        continuation.yield(.open)
        try await waitFor { model.listState.status == .error }
        #expect(model.isListSaved)
        #expect(model.showsSavedRows)
        #expect(model.chats?.contains(where: { $0.id == old.id }) == true)
        failSecondPage.withLock { $0 = false }
        await model.refresh()
        try await waitFor {
            !model.isListSaved && model.chats?.contains(where: { $0.id == old.id }) == false
        }
        #expect(!model.showsSavedRows)
    }

    @Test func goingOfflineAddsTheSavedChats() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a"), b = chat("b")
        for id in ["a", "b"] { _ = await copies.write("chat:\(id)", Data("x".utf8)) }
        let list = SavedChatList(copies: copies)
        await list.savePage([a])
        await list.opened(b)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [a] }, savedList: list, watch: { stream })
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["a"] && !model.isListSaved }
        continuation.yield(disconnected(true))
        try await waitFor {
            model.chats?.map(\.id) == ["a", "b"] && model.isListSaved && !model.isMissing(b)
        }
        continuation.yield(.open)
        try await waitFor { !model.isOffline && model.isWatchConnected == true }
        await model.refresh()
        try await waitFor { model.chats?.map(\.id) == ["a"] && !model.isListSaved }
    }

    @Test func aSavedSubAgentOfASubAgentIsReachable() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = makeChat(
            id: "root",
            updatedAt: "2026-06-15T11:00:00Z",
            extra: ["children": [chatObject(id: "child", updatedAt: "2026-06-15T11:00:00Z")]]
        )
        let deep = makeChat(
            id: "deep",
            updatedAt: "2026-06-15T11:00:00Z",
            extra: ["parent_chat_id": "child"]
        )
        _ = await copies.write("chat:deep", Data("x".utf8))
        let list = SavedChatList(copies: copies)
        await list.savePage([root])
        await list.opened(deep)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [root] }, savedList: list, watch: { stream })
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["root"] && !model.isListSaved }
        #expect(model.chats?.first?.children.map(\.id) == ["child"])

        continuation.yield(disconnected(true))
        try await waitFor {
            model.chats?.map(\.id) == ["root", "deep"]
                && model.chats?.first { $0.id == "deep" }?.parentChatID == nil
        }
    }

    @Test func aFilteredRowKnowsItsCopy() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = chat("c")
        _ = await copies.write("chat:c", Data("x".utf8))
        let list = SavedChatList(copies: copies)
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: { [c] }, savedList: list, watch: { stream })
        model.setParams(ChatListParams(archived: true, sources: [.createdByMe]))
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["c"] }
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline && model.keptChatIDs.contains("c") }
        #expect(!model.isMissing(c))
    }

    @Test func forgottenCopiesAreMissing() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = chat("a")
        let list = SavedChatList(copies: copies)
        await list.savePage([a])
        let gate = Gate()
        defer { gate.open() }
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = makeModel(chats: {
            await gate.wait()
            return [a]
        }, savedList: list, watch: { stream })
        model.start()
        try await waitFor { model.isListSaved && model.chats?.map(\.id) == ["a"] }
        _ = await copies.write("chat:a", Data("x".utf8))
        gate.open()
        try await waitFor { !model.isListSaved }
        continuation.yield(disconnected(true))
        try await waitFor { model.isOffline && model.keptChatIDs.contains("a") }
        model.forgetSavedChats()
        #expect(model.isMissing(a))
    }
}
