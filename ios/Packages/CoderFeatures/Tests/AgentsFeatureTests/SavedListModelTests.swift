import AgentsFeature
import CoderModels
import Foundation
import QueryCache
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
        savedList: SavedChatList?
    ) -> AgentsListModel {
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { _, _ in try await chats() },
            projects: { [] },
            organizations: { [] },
            models: { _ in models },
            watch: { AsyncStream { _ in } }
        )
        return AgentsListModel(
            cache: QueryCache(sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { parseStamp("2026-06-15T12:00:00Z") },
            savedList: { savedList }
        )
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
        copies.open()
        try await waitFor {
            let stored = try? await readChats(copies, "chats")
            return stored?.map(\.id) == ["c"]
        }
        #expect(model.chats?.map(\.id) == ["c"])
        #expect(!model.isListSaved)
    }

    @Test func aFilteredListIsNotSaved() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = SavedChatList(copies: copies)
        let z = chat("z")
        let model = makeModel(chats: { [z] }, savedList: list)
        model.setParams(ChatListParams(archived: true, sources: [.createdByMe]))
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["z"] }
        #expect(try await readChats(copies, "chats") == nil)
        #expect(model.listConfirmedAt == nil)
    }

    @Test func withoutAStoreNothingIsSaved() async throws {
        let a = chat("a")
        let model = makeModel(chats: { [a] }, savedList: nil)
        model.start()
        try await waitFor { model.chats?.map(\.id) == ["a"] }
        #expect(!model.isListSaved)
    }
}
