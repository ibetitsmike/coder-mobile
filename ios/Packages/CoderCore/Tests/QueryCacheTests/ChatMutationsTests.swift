import CoderModels
import CoderTestSupport
import Foundation
@testable import QueryCache
import Testing

struct RequestFailed: Error {}

/// Records each request and what the cache held while it was in flight.
@MainActor
final class MutationRecorder {
    var requests: [(chatID: String, request: UpdateChatRequest)] = []
    var deletes: [String] = []
    var inFlight: [Chat?] = []
}

@MainActor
@Suite("Chat mutations (docs/06 section 5.2)")
struct ChatMutationsTests {
    let listKey = QueryKey.chatList(ChatListParams(sources: [.createdByMe]))

    func setUp(
        _ chats: [Chat],
        fail: Bool = false,
        deleteFails: Bool = false
    ) -> (ChatMutations, MutationRecorder) {
        let cache = QueryCache()
        cache.setData(listKey, as: ChatPages.self) { _ in ChatPages(pages: [chats], pageParams: [0]) }
        let recorder = MutationRecorder()
        let key = listKey
        let service = ChatMutations.Service(
            updateChat: { chatID, request in
                await MainActor.run {
                    recorder.requests.append((chatID, request))
                    let row = cache.data(key, as: ChatPages.self)?.pages.joined().first { $0.id == chatID }
                    recorder.inFlight.append(row)
                }
                if fail { throw RequestFailed() }
            },
            deleteWorkspace: { workspaceID in
                await MainActor.run { recorder.deletes.append(workspaceID) }
                if deleteFails { throw RequestFailed() }
                return nil
            }
        )
        return (ChatMutations(cache: cache, service: service), recorder)
    }

    /// Puts a list on screen; its refetches never answer.
    func observe(_ key: QueryKey, in cache: QueryCache) {
        cache.observe(InfiniteQueryDefinition<[Chat]>(
            key: key,
            options: QueryOptions(staleTime: .seconds(86_400)),
            initialPageParam: 0,
            nextPageParam: { _, _ in nil },
            fetchPage: { _ in
                try await Task.sleep(for: .seconds(86_400))
                return []
            }
        ))
    }

    func row(_ mutations: ChatMutations, _ id: String) -> Chat? {
        mutations.cache.data(listKey, as: ChatPages.self)?.pages.joined().first { $0.id == id }
    }

    func chats() throws -> [Chat] {
        var chats = Array(try Fixture.chats().prefix(4))
        for index in chats.indices {
            chats[index].pinOrder = 0
            chats[index].archived = false
            chats[index].hasUnread = false
            chats[index].projectID = nil
        }
        chats[0].pinOrder = 1
        chats[1].pinOrder = 2
        return chats
    }

    @Test("Pin sends pin_order 1 and shows the chat last in Pinned while it runs")
    func pin() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        try await mutations.pin(chats[2].id)
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(pinOrder: 1)])
        #expect(recorder.inFlight.first??.pinOrder == 3)
    }

    @Test("Pin clamps an optimistic order at Int32.max")
    func pinAtInt32Limit() async throws {
        var chats = try chats()
        chats[0].pinOrder = Int32.max
        let (mutations, _) = setUp(chats)
        mutations.cache.setData(.chatEntity(chatID: chats[2].id), as: Chat.self) { _ in chats[2] }
        try await mutations.pin(chats[2].id)
        #expect(row(mutations, chats[2].id)?.pinOrder == Int32.max)
        #expect(mutations.cache.data(.chatEntity(chatID: chats[2].id), as: Chat.self)?.pinOrder == Int32.max)
        #expect(row(mutations, chats[0].id)?.pinOrder == Int32.max)
    }

    @Test("A failed pin restores the previous pin order and rethrows")
    func pinFails() async throws {
        let chats = try chats()
        let (mutations, _) = setUp(chats, fail: true)
        await #expect(throws: RequestFailed.self) { try await mutations.pin(chats[2].id) }
        #expect(row(mutations, chats[2].id)?.pinOrder == 0)
    }

    @Test("Unpin sends pin_order 0")
    func unpin() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        try await mutations.unpin(chats[0].id)
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(pinOrder: 0)])
        #expect(recorder.inFlight.first??.pinOrder == 0)
    }

    @Test("Reorder sends the 1-based position and renumbers the cached pins")
    func reorder() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        observe(listKey, in: mutations.cache)
        try await mutations.reorderPinned(chats[1].id, to: chats[0].id)
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(pinOrder: 1)])
        #expect(row(mutations, chats[1].id)?.pinOrder == 1)
        #expect(row(mutations, chats[0].id)?.pinOrder == 2)
    }

    @Test("In a project's list, a move counts the owner's other pins, not gaps or shared chats")
    func reorderInProject() async throws {
        var chats = try chats()
        for (index, order) in [1, 3, 4, 6].enumerated() { chats[index].pinOrder = Int32(order) }
        chats[1].projectID = "project"
        chats[3].projectID = "project"
        var shared = chats[0]
        shared.id = "shared"
        shared.ownerID = "someone-else"
        shared.pinOrder = 2
        let (mutations, recorder) = setUp(chats + [shared])
        let projectKey = QueryKey.chatProjectList(projectID: "project", params: ChatListParams(sources: [.createdByMe]))
        mutations.cache.setData(projectKey, as: ChatPages.self) { _ in ChatPages(pages: [[chats[1], chats[3]]], pageParams: [0]) }
        observe(listKey, in: mutations.cache)
        observe(projectKey, in: mutations.cache)
        // A list from an earlier filter still has a chat unpinned since.
        var unpinned = chats[0]
        unpinned.id = "unpinned"
        mutations.cache.setData(.chatList(ChatListParams(sources: [])), as: ChatPages.self) { _ in
            ChatPages(pages: [[unpinned]], pageParams: [0])
        }

        try await mutations.reorderPinned(chats[1].id, to: chats[3].id)
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(pinOrder: 4)])
        let order = [chats[0], chats[2], chats[3], chats[1]].map(\.id)
        #expect(order.map { row(mutations, $0)?.pinOrder } == [1, 2, 3, 4])
        #expect(row(mutations, "shared")?.pinOrder == 2)
        let scoped = mutations.cache.data(projectKey, as: ChatPages.self)?.pages.first
        #expect(scoped?.map(\.pinOrder) == [4, 3])
    }

    @Test("Moves made in quick succession are sent in order, each from the order before it")
    func reorderInSuccession() async throws {
        var chats = try chats()
        for index in chats.indices { chats[index].pinOrder = Int32(index + 1) }
        let (mutations, recorder) = setUp(chats)
        observe(listKey, in: mutations.cache)
        let first = Task { try await mutations.reorderPinned(chats[0].id, to: chats[3].id) }
        let second = Task { try await mutations.reorderPinned(chats[1].id, to: chats[0].id) }
        try await first.value
        try await second.value
        #expect(recorder.requests.map(\.chatID) == [chats[0].id, chats[1].id])
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(pinOrder: 4), UpdateChatRequest(pinOrder: 4)])
        #expect([2, 3, 0, 1].map { row(mutations, chats[$0].id)?.pinOrder } == [1, 2, 3, 4])
    }

    @Test("Mark as read clears has_unread at once; a failure restores it")
    func markRead() async throws {
        var chats = try chats()
        chats[2].hasUnread = true
        let (mutations, recorder) = setUp(chats, fail: true)
        await #expect(throws: RequestFailed.self) { try await mutations.setRead(chats[2].id, read: true) }
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(read: true)])
        #expect(recorder.inFlight.first??.hasUnread == false)
        #expect(row(mutations, chats[2].id)?.hasUnread == true)
        #expect(!mutations.isUpdatingReadState(chats[2].id))
    }

    @Test("Mark as unread patches a nested child in place")
    func markUnreadChild() async throws {
        var chats = try chats()
        var child = chats[3]
        child.id = "child-1"
        child.parentChatID = chats[2].id
        chats[2].children = [child]
        let (mutations, _) = setUp(chats)
        try await mutations.setRead("child-1", read: false)
        #expect(row(mutations, chats[2].id)?.children.first?.hasUnread == true)
    }

    @Test("Move sends the project, and removing sends the nil UUID")
    func move() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        try await mutations.moveToProject(chats[2].id, projectID: "project-1")
        try await mutations.moveToProject(chats[2].id, projectID: nil)
        #expect(recorder.requests.map(\.request) == [
            UpdateChatRequest(projectID: "project-1"),
            UpdateChatRequest(projectID: "00000000-0000-0000-0000-000000000000"),
        ])
        #expect(recorder.inFlight.first??.projectID == "project-1")
    }

    @Test("A failed move restores only project_id")
    func moveFails() async throws {
        var chats = try chats()
        chats[2].projectID = "old"
        let (mutations, _) = setUp(chats, fail: true)
        await #expect(throws: RequestFailed.self) { try await mutations.moveToProject(chats[2].id, projectID: "new") }
        #expect(row(mutations, chats[2].id)?.projectID == "old")
    }

    @Test("Archive flags the row and clears its pin while it runs, then drops it from the active list")
    func archive() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        try await mutations.archive(chats[0].id)
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(archived: true)])
        #expect(recorder.inFlight.first??.archived == true)
        #expect(recorder.inFlight.first??.pinOrder == 0)
        #expect(row(mutations, chats[0].id) == nil)
        #expect(!mutations.isArchiving(chats[0].id))
    }

    @Test("A failed unarchive puts the row back to archived")
    func unarchiveFails() async throws {
        var chats = try chats()
        chats[2].archived = true
        let (mutations, recorder) = setUp(chats, fail: true)
        await #expect(throws: RequestFailed.self) { try await mutations.unarchive(chats[2].id) }
        #expect(recorder.inFlight.first??.archived == false)
        #expect(row(mutations, chats[2].id)?.archived == true)
    }

    @Test("Archive and delete archives first, then deletes; a failed archive skips the delete")
    func archiveAndDelete() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        _ = try await mutations.archiveAndDelete(chats[0].id, workspaceID: "ws-1")
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(archived: true)])
        #expect(recorder.deletes == ["ws-1"])

        let (failing, failingRecorder) = setUp(chats, fail: true)
        do {
            _ = try await failing.archiveAndDelete(chats[0].id, workspaceID: "ws-1")
            Issue.record("expected a failure")
        } catch {
            #expect(error.step == .archive)
        }
        #expect(failingRecorder.deletes.isEmpty)
    }

    @Test("Deleting the workspace invalidates the workspace lists and quota; archiving alone does not")
    func archiveAndDeleteInvalidatesWorkspaceLists() async throws {
        let chats = try chats()
        let workspaces = QueryKey.workspaces(q: "owner:me")
        let quota = QueryKey.workspaceQuota(organizationName: "coder", username: "jordan")
        let (mutations, _) = setUp(chats)
        mutations.cache.setData(workspaces, as: [String].self) { _ in [] }
        mutations.cache.setData(quota, as: WorkspaceQuota.self) { _ in WorkspaceQuota(creditsConsumed: 4, budget: 20) }
        _ = try await mutations.archiveAndDelete(chats[1].id, workspaceID: nil)
        #expect(!mutations.cache.state(workspaces).isInvalidated)
        #expect(!mutations.cache.state(quota).isInvalidated)
        _ = try await mutations.archiveAndDelete(chats[0].id, workspaceID: "ws-1")
        #expect(mutations.cache.state(workspaces).isInvalidated)
        #expect(mutations.cache.state(quota).isInvalidated)
    }

    @Test("A failed delete reports the delete step")
    func deleteFails() async throws {
        let chats = try chats()
        let (mutations, _) = setUp(chats, deleteFails: true)
        do {
            _ = try await mutations.archiveAndDelete(chats[0].id, workspaceID: "ws-1")
            Issue.record("expected a failure")
        } catch {
            #expect(error.step == .delete)
        }
    }

    @Test("Rename sends the title and leaves the cached title to the refetch")
    func rename() async throws {
        let chats = try chats()
        let (mutations, recorder) = setUp(chats)
        try await mutations.rename(chats[0].id, title: "New title")
        #expect(recorder.requests.map(\.request) == [UpdateChatRequest(title: "New title")])
        #expect(row(mutations, chats[0].id)?.title == chats[0].title)
    }
}
