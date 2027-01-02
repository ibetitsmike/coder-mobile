import CoderAPI
import CoderModels
import QueryCache
import Testing
@testable import ProjectsFeature

@MainActor
@Suite("Chats of a project in the column")
struct ProjectColumnTests {
    private let cache = QueryCache(sleep: { _ in })

    private let log = CallLog()

    /// Serves `list` in the server's pages.
    private func chats(_ list: [Chat], of projectID: String = "p-1", failsAfter offset: Int = .max) -> ProjectChats {
        var service = makeService()
        let log = log
        service.chats = { id, _, start in
            log.append("\(id) \(start)")
            if start >= offset { throw APIError.http(status: 403, response: nil, body: nil) }
            return Array(list.dropFirst(start).prefix(ChatListParams.pageLimit))
        }
        return ProjectChats(projectID: projectID, cache: cache, service: service, currentUserID: "user-me")
    }

    private func list(_ count: Int, in projectID: String = "p-1") throws -> [Chat] {
        try (0..<count).map { try chat("\(projectID)-\($0)", projectID: projectID) }
    }

    private func observe(_ chats: ProjectChats) async -> QueryObservations {
        let queries = QueryObservations(cache: cache)
        queries.observe(chats.query)
        await until { chats.state.fetchStatus == .idle }
        return queries
    }

    private func load(_ list: [Chat]) async -> ProjectChats {
        let chats = chats(list)
        _ = await observe(chats)
        return chats
    }

    /// Takes the steps as the list does, until one is no page. Returns the last one.
    private func search(_ state: ProjectColumnState, in chats: ProjectChats) async -> ProjectColumnState.Step {
        while case .loadPage = state.step(in: chats) {
            state.loadPage(of: chats)
            #expect(state.step(in: chats) == .wait)
            await until { chats.state.fetchStatus == .idle }
        }
        return state.step(in: chats)
    }

    @Test("All chats of the loaded pages show, pinned ones first")
    func order() async throws {
        let pinned = [try chat("pin-2", projectID: "p-1", pinOrder: 2), try chat("pin-1", projectID: "p-1", pinOrder: 1)]
        let chats = await load(try list(20) + pinned)
        #expect(chats.rows(expanded: [])?.map(\.id) == ["pin-1", "pin-2"] + (0..<20).map { "p-1-\($0)" })
        #expect(!chats.state.hasNextPage)
    }

    @Test("Nothing shows before the first page is there")
    func loading() {
        #expect(chats([]).rows(expanded: []) == nil)
    }

    @Test("Each project loads its own next page")
    func pages() async throws {
        let one = chats(try list(120)), two = chats(try list(60, in: "p-2"), of: "p-2")
        let queries = [await observe(one), await observe(two)]
        #expect(one.rows(expanded: [])?.count == 50)
        #expect(two.rows(expanded: [])?.count == 50)
        one.loadMore()
        await until { one.state.fetchStatus == .idle }
        #expect(one.rows(expanded: [])?.count == 100)
        #expect(two.rows(expanded: [])?.count == 50)
        #expect(log.calls == ["p-1 0", "p-2 0", "p-1 50"])
        withExtendedLifetime(queries) {}
    }

    @Test("The open chat is looked for in further pages, one after the other, then scrolled to")
    func findsTheOpenChat() async throws {
        let chats = chats(try list(400))
        let state = ProjectColumnState()
        state.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["p-1-170"]))
        #expect(state.step(in: chats) == .wait)
        let queries = await observe(chats)
        #expect(await search(state, in: chats) == .scroll(to: "p-1-170"))
        #expect(log.calls == ["p-1 0", "p-1 50", "p-1 100", "p-1 150"])
        withExtendedLifetime(queries) {}
    }

    @Test("The search ends after five further pages, and not again when the list appears again")
    func endsAfterFivePages() async throws {
        let chats = chats(try list(600))
        let state = ProjectColumnState()
        let item = OpenProjectItem(projectID: "p-1", chatIDs: ["p-1-599"])
        state.follow(item)
        let queries = await observe(chats)
        #expect(await search(state, in: chats) == .stop)
        #expect(log.calls.count == 6)
        state.columnAppears(with: item)
        #expect(await search(state, in: chats) == .stop)
        #expect(log.calls.count == 6)
        // Another chat is looked for from the start.
        state.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["p-1-598"]))
        #expect(state.step(in: chats) == .loadPage(1))
        withExtendedLifetime(queries) {}
    }

    @Test("The search ends with a page that fails")
    func endsWithAFailure() async throws {
        let chats = chats(try list(400), failsAfter: 50)
        let state = ProjectColumnState()
        state.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["p-1-170"]))
        let queries = await observe(chats)
        #expect(await search(state, in: chats) == .stop)
        #expect(chats.rows(expanded: [])?.count == 50)
        withExtendedLifetime(queries) {}
    }

    @Test("It scrolls to a chat that opened elsewhere, not to one chosen in the column or after the user closed or scrolled")
    func whenItScrolls() async throws {
        let chats = await load(try list(20))
        func item(_ id: String) -> OpenProjectItem { OpenProjectItem(projectID: "p-1", chatIDs: [id]) }
        let state = ProjectColumnState()
        state.follow(item("p-1-9"))
        #expect(state.step(in: chats) == .scroll(to: "p-1-9"))
        state.stopRevealing()
        state.follow(item("p-1-9"))
        #expect(state.step(in: chats) == .stop)

        state.choose("p-1-3")
        state.follow(item("p-1-3"))
        #expect(state.step(in: chats) == .stop)
        state.follow(item("p-1-4"))
        #expect(state.step(in: chats) == .scroll(to: "p-1-4"))
        state.follow(OpenProjectItem(projectID: "p-1"))
        #expect(state.step(in: chats) == .stop)

        state.columnAppears(with: item("p-1-4"))
        #expect(state.step(in: chats) == .scroll(to: "p-1-4"))
        state.toggle("p-1")
        #expect(state.step(in: chats) == .stop)
        state.columnAppears(with: item("p-1-4"))
        #expect(state.step(in: chats) == .stop)
    }

    @Test("The fill is on the open chat, or on its project when the chat is not below it")
    func fill() {
        let chat = OpenProjectItem(projectID: "p-1", chatIDs: ["c-1"])
        #expect(OpenProjectItem(projectID: "p-1").filledChat(shown: ["c-1"]) == nil)
        #expect(chat.filledChat(shown: ["c-1", "c-2"]) == "c-1")
        #expect(chat.filledChat(shown: ["c-2"]) == nil)
    }

    @Test("An open subagent has the fill while it shows, else its chat, else the project")
    func subagentFill() async throws {
        var parent = try chat("c-1", projectID: "p-1")
        parent.children = [try chat("c-child", parentChatID: "c-1")]
        let chats = await load([parent])
        let item = try #require(cache.openProjectItem(ofChat: "c-child"))
        #expect(chats.rows(expanded: [])?.count == 1)
        #expect(item.filledChat(shown: (chats.rows(expanded: ["c-1"]) ?? []).map(\.id)) == "c-child")
        #expect(item.filledChat(shown: (chats.rows(expanded: []) ?? []).map(\.id)) == "c-1")
        #expect(item.filledChat(shown: []) == nil)
    }

    @Test("A project opens with its page or a chat, and stays closed until another one opens")
    func follow() {
        let projects = ProjectColumnState()
        projects.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["c-1"]))
        #expect(projects.ids == ["p-1"])
        projects.toggle("p-1")
        // Settings, then the same chat again.
        projects.follow(nil)
        projects.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["c-1"]))
        #expect(projects.ids.isEmpty)
        projects.follow(OpenProjectItem(projectID: "p-1", chatIDs: ["c-2"]))
        #expect(projects.ids == ["p-1"])
        projects.toggle("p-1")
        projects.follow(OpenProjectItem(projectID: "p-1"))
        #expect(projects.ids == ["p-1"])
        projects.toggle("p-2")
        #expect(projects.ids == ["p-1", "p-2"])
    }

    @Test("Screen readers hear whether a project is open")
    func labels() {
        #expect(ProjectRowView.stateLabel(true) == "Expanded")
        #expect(ProjectRowView.stateLabel(false) == "Collapsed")
        #expect(ProjectRowView.toggleLabel(true) == "Hide chats")
        #expect(ProjectRowView.toggleLabel(false) == "Show chats")
    }

    @Test("A tap on a project opens it and never closes it")
    func tap() {
        let projects = ProjectColumnState()
        projects.open("p-1")
        projects.open("p-1")
        #expect(projects.ids == ["p-1"])
    }

    @Test("An open subagent is in the project of its chat")
    func subagent() async throws {
        _ = await load([try chat("c-1", projectID: "p-1")])
        let child = try chat("c-child", parentChatID: "c-1")
        cache.setData(.chatEntity(chatID: child.id), as: Chat.self) { _ in child }
        #expect(cache.openProjectItem(ofChat: "c-child") == OpenProjectItem(projectID: "p-1", chatIDs: ["c-child", "c-1"]))
        #expect(cache.openProjectItem(ofChat: "c-1") == OpenProjectItem(projectID: "p-1", chatIDs: ["c-1"]))
        #expect(cache.openProjectItem(ofChat: "unknown") == nil)
    }
}
