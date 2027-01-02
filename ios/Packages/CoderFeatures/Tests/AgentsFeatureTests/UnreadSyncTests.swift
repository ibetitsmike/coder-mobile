import AgentsFeature
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import Testing

/// The server's read state behind the list endpoint. A list request reads
/// `has_unread` when it arrives; while `holdsLists` is set its answer waits
/// for `releaseLists()`, as a slow response that predates a later mark does.
@MainActor
private final class UnreadServer {
    var unread: Set<String>
    /// Status and `updated_at` by chat ID; others are waiting since 11:00.
    var statuses: [String: (status: String, updatedAt: String)] = [:]
    /// Root chat IDs, each with its nested sub-agent IDs.
    let tree: [(root: String, children: [String])]
    var holdsLists = false
    private(set) var listReads = 0
    private(set) var readPatches: [String] = []
    private var held: [CheckedContinuation<Void, Never>] = []

    init(unread: Set<String>, tree: [(root: String, children: [String])]) {
        self.unread = unread
        self.tree = tree
    }

    func list() async -> [Chat] {
        listReads += 1
        let rows = tree.map { root, children in
            let (status, updatedAt) = statuses[root] ?? ("waiting", "2026-06-15T11:00:00Z")
            return makeChat(id: root, status: status, updatedAt: updatedAt, extra: [
                "has_unread": unread.contains(root),
                "children": children.map {
                    chatObject(id: $0, updatedAt: "2026-06-15T11:00:00Z", extra: [
                        "has_unread": unread.contains($0), "parent_chat_id": root,
                    ])
                },
            ])
        }
        if holdsLists { await withCheckedContinuation { held.append($0) } }
        return rows
    }

    func releaseLists() {
        let waiting = held
        held = []
        for request in waiting { request.resume() }
    }

    func patch(_ chatID: String, _ request: UpdateChatRequest) {
        guard let read = request.read else { return }
        if read { unread.remove(chatID) } else { unread.insert(chatID) }
        readPatches.append(chatID)
    }
}

/// The list's read state against the server's across chat visits, with the
/// app's wiring: the screen reports its stream's start, open and stop, and
/// a stop of a started stream sends `read: true` through the shared
/// mutations (`AppModel`, `ChatScreenModels.stop`).
@MainActor
@Suite("Unread dots follow the server across chat visits")
struct UnreadSyncTests {
    private let server: UnreadServer
    private let model: AgentsListModel
    private let actions: ChatActionsModel

    init() {
        let server = UnreadServer(unread: [], tree: [("c1", ["k1"]), ("c2", [])])
        let cache = QueryCache()
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ] as [String: Any])
        model = AgentsListModel(
            cache: cache,
            service: AgentsListService(
                chats: { _, _ in await server.list() },
                projects: { [] },
                organizations: { [makeOrganization()] },
                models: { _ in models },
                watch: { AsyncStream { _ in } }
            ),
            currentUserID: "me",
            clock: { parseStamp("2026-06-15T12:00:00Z") }
        )
        actions = ChatActionsModel(
            cache: cache,
            service: ChatActionsService(
                mutations: ChatMutations.Service(
                    updateChat: { chatID, request in await server.patch(chatID, request) },
                    deleteWorkspace: { _ in nil }
                ),
                proposeTitle: { _ in "" },
                workspace: { _ in throw CancellationError() },
                workspaceBuilds: { _ in [] },
                canShare: { _, _ in true },
                chatACL: { _ in ChatACL(users: [], groups: []) },
                updateChatACL: { _, _ in },
                members: { _ in [] },
                groups: { _ in [] }
            ),
            currentUserID: "me",
            deploymentURL: URL(string: "https://coder.example.com")!
        )
        model.markReadOnServer = { [actions] in actions.markReadAfterVisit($0) }
        self.server = server
    }

    // MARK: Helpers

    private func start(unread: Set<String>) async throws {
        server.unread = unread
        model.start()
        try await until { row("c1") != nil }
    }

    /// The cached row, a root or a nested child.
    private func row(_ chatID: String) -> Chat? {
        let pages = model.cache.data(model.listKey, as: ChatPages.self)?.pages ?? []
        for chat in pages.joined() {
            if chat.id == chatID { return chat }
            if let child = chat.children.first(where: { $0.id == chatID }) { return child }
        }
        return nil
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// Lets every held and later list answer land, then waits for the
    /// lists and the read updates to go idle.
    private func settle() async throws {
        server.holdsLists = false
        for _ in 0..<200 {
            server.releaseLists()
            try await Task.sleep(for: .milliseconds(5))
            if !model.listState.isFetching, !actions.mutations.isUpdatingReadState("c1"),
               !actions.mutations.isUpdatingReadState("k1") { break }
        }
        try await Task.sleep(for: .milliseconds(20))
        server.releaseLists()
    }

    /// Waits until a list request read the server, so its answer predates
    /// what the test changes next.
    private func listRead(after reads: Int) async throws {
        try await until { server.listReads > reads }
    }

    private func frame(_ kind: String, _ chatID: String, parentID: String? = nil, status: String = "waiting", at time: String) -> ChatWatchEvent {
        var extra: [String: Any] = [:]
        if let parentID { extra["parent_chat_id"] = parentID }
        return decodeFixture(ChatWatchEvent.self, [
            "kind": kind,
            "chat": chatObject(id: chatID, status: status, updatedAt: time, extra: extra),
        ] as [String: Any])
    }

    private func apply(_ event: ChatWatchEvent) {
        model.cache.applyChatWatchEvent(event, activeChatID: model.activeChatID, hasPRStatusFilter: false)
    }

    /// Open the chat and let the stream start and open; the server marks it
    /// read on accept unless `acceptMarks` is false.
    private func visitWithOpenStream(_ chatID: String, acceptMarks: Bool = true) {
        model.showChat(chatID)
        model.chatStreamStarted(chatID)
        if acceptMarks { server.unread.remove(chatID) }
        model.chatStream(chatID, isOpen: true)
    }

    // MARK: Stale list reads after a read visit (m1 2, 3, 4)

    @Test("Backing out after the stream opened: the open's slower refetch does not bring the dot back")
    func backOutAfterStream() async throws {
        try await start(unread: ["c1"])
        server.holdsLists = true
        let reads = server.listReads
        model.showChat("c1")
        try await listRead(after: reads) // before the stream: c1 unread
        model.chatStreamStarted("c1")
        server.unread.remove("c1")
        model.chatStream("c1", isOpen: true)
        model.showChat(nil)
        model.chatScreenStopped("c1")
        try await settle()
        #expect(server.unread.isEmpty)
        #expect(row("c1")?.hasUnread == false)
        #expect(server.readPatches == ["c1"])
    }

    @Test("A sidebar tap on another chat: its open's refetch races the closing stream's mark and loses")
    func sidebarTapRacesCloseMark() async throws {
        try await start(unread: ["c1", "c2"])
        visitWithOpenStream("c1", acceptMarks: false)
        try await settle()
        server.holdsLists = true
        let reads = server.listReads
        model.chatScreenStopped("c1")
        model.showChat("c2")
        try await listRead(after: reads)
        server.unread.remove("c1") // the closed handler's deferred mark
        try await settle()
        #expect(!server.unread.contains("c1"))
        #expect(row("c1")?.hasUnread == false)
    }

    @Test("A stream that opens while its chat is hidden, then a pop to the root: no dot on the read chat")
    func hiddenOpenThenPop() async throws {
        try await start(unread: ["c1"])
        model.showChat("c1")
        try await settle()
        server.holdsLists = true
        let reads = server.listReads
        model.showChat("pushed") // restores c1's dot and rereads the lists
        try await listRead(after: reads)
        model.chatStreamStarted("c1")
        server.unread.remove("c1")
        model.chatStream("c1", isOpen: true)
        model.chatScreenStopped("c1")
        model.showChat(nil)
        try await settle()
        #expect(server.unread.isEmpty)
        #expect(row("c1")?.hasUnread == false)
    }

    // MARK: Nested sub-agent rows (m1 5)

    @Test("A nested sub-agent row loses its dot on open and stays read after the visit")
    func nestedChildRead() async throws {
        try await start(unread: ["k1"])
        server.holdsLists = true
        let reads = server.listReads
        model.showChat("k1")
        #expect(row("k1")?.hasUnread == false)
        try await listRead(after: reads)
        model.chatStreamStarted("k1")
        server.unread.remove("k1")
        model.chatStream("k1", isOpen: true)
        model.showChat(nil)
        model.chatScreenStopped("k1")
        try await settle()
        #expect(server.unread.isEmpty)
        #expect(row("k1")?.hasUnread == false)
    }

    @Test("A reply to a chat under another page stays unread, also once the chat closes")
    func replyWhileCovered() async throws {
        try await start(unread: [])
        model.showChat("c1")
        model.chatStreamStarted("c1")
        model.chatStream("c1", isOpen: true)
        model.showChat(nil)
        model.chatScreenStopped("c1") // another page covers it
        model.chatStream("c1", isOpen: false) // the socket closes after that
        try await settle()
        #expect(server.readPatches == ["c1"])
        server.unread.insert("c1")
        apply(frame("status_change", "c1", at: "2026-06-15T12:00:01Z"))
        try await settle()
        model.chatScreenStopped("c1") // another row was chosen
        try await settle()
        #expect(server.readPatches == ["c1"])
        #expect(row("c1")?.hasUnread == true)
    }

    // MARK: Replies during a short visit (m1 1)

    @Test("A reply that lands during a short visit shows once the visit ends, though another frame follows it")
    func replyDuringShortVisit() async throws {
        try await start(unread: [])
        model.showChat("c1")
        try await settle()
        server.holdsLists = true
        let reads = server.listReads
        server.unread.insert("c1") // the agent's turn
        apply(frame("status_change", "c1", at: "2026-06-15T12:00:01Z"))
        try await listRead(after: reads)
        model.showChat(nil)
        model.chatScreenStopped("c1") // the stream never started
        apply(frame("title_change", "c2", at: "2026-06-15T12:00:02Z"))
        try await settle()
        #expect(row("c1")?.hasUnread == true)
        #expect(server.readPatches.isEmpty)
    }

    @Test("A sub-agent's reply during a short visit shows once the visit ends")
    func childReplyDuringShortVisit() async throws {
        try await start(unread: [])
        model.showChat("k1")
        try await settle()
        server.unread.insert("k1")
        apply(frame("status_change", "k1", parentID: "c1", at: "2026-06-15T12:00:01Z"))
        model.showChat(nil)
        model.chatScreenStopped("k1")
        try await settle()
        #expect(row("k1")?.hasUnread == true)
    }

    // MARK: Narrow races (m1 6, 7)

    @Test("A sub-agent's status frame that arrives after Mark as read does not keep the dot")
    func childFrameAfterMarkRead() async throws {
        try await start(unread: ["k1"])
        let child = try #require(row("k1"))
        actions.setRead(child, true)
        try await until { server.readPatches == ["k1"] }
        try await settle()
        #expect(row("k1")?.hasUnread == false)
        // The frame of the turn that made it unread, applied late.
        apply(frame("status_change", "k1", parentID: "c1", at: "2026-06-15T11:00:00Z"))
        try await settle()
        #expect(server.unread.isEmpty)
        #expect(row("k1")?.hasUnread == false)
    }

    @Test("Leaving while the stream's handshake completes: no dot the server cleared comes back")
    func leaveDuringHandshake() async throws {
        try await start(unread: ["c1"])
        model.showChat("c1")
        try await settle()
        model.chatStreamStarted("c1") // the upgrade request is out; `.open` never arrives
        server.holdsLists = true
        let reads = server.listReads
        model.showChat(nil)
        model.chatScreenStopped("c1")
        try await listRead(after: reads)
        server.unread.remove("c1") // the server accepted; its marks run after the read
        try await settle()
        #expect(server.unread.isEmpty)
        #expect(row("c1")?.hasUnread == false)
    }

    // MARK: Busy lists

    @Test("Frames that keep coming during a list refetch neither cancel nor restart it, and it lands under the newest status")
    func framesDuringOneRefetch() async throws {
        try await start(unread: [])
        server.holdsLists = true
        let reads = server.listReads
        server.statuses["c1"] = ("running", "2026-06-15T12:00:00Z")
        server.unread.insert("k1") // no frame carries this: only a refetch's answer
        apply(frame("status_change", "c1", status: "running", at: "2026-06-15T12:00:00Z"))
        try await listRead(after: reads)
        var newest = ChatStatus.waiting
        for second in 1...20 {
            newest = second.isMultiple(of: 2) ? .waiting : .running
            let status = newest == .running ? "running" : "waiting"
            let time = String(format: "2026-06-15T12:00:%02dZ", second)
            server.statuses["c2"] = (status, time)
            apply(frame("status_change", "c2", status: status, at: time))
            apply(frame("title_change", "c1", at: time))
        }
        #expect(server.listReads == reads + 1)
        server.releaseLists() // the one refetch, which read c2 before every frame
        try await until { server.listReads == reads + 2 }
        #expect(server.listReads == reads + 2) // one more, queued by the frames
        #expect(row("k1")?.hasUnread == true) // the first refetch landed
        #expect(row("c1")?.status == .running)
        #expect(row("c2")?.status == newest)
        try await settle()
        #expect(server.listReads == reads + 2)
        #expect(row("c2")?.status == newest)
    }

    // MARK: B6

    @Test("Backing out before the stream starts keeps a root or nested chat unread and sends no read request")
    func backOutBeforeStreamStarts() async throws {
        try await start(unread: ["c1", "k1"])
        for chatID in ["c1", "k1"] {
            model.showChat(chatID)
            #expect(row(chatID)?.hasUnread == false)
            model.showChat(nil)
            model.chatScreenStopped(chatID)
            try await settle()
            #expect(row(chatID)?.hasUnread == true)
        }
        #expect(server.unread == ["c1", "k1"])
        #expect(server.readPatches.isEmpty)
    }
}
