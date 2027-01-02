import CoderModels
import QueryCache
import Testing
@testable import ProjectsFeature

@MainActor
@Suite("Chats of a project in the column")
struct ProjectColumnTests {
    private let cache = QueryCache(sleep: { _ in })

    private func chats(_ list: [Chat]) -> ProjectChats {
        ProjectChats(projectID: "p-1", cache: cache, service: makeService(chats: list), currentUserID: "user-me")
    }

    private func load(_ list: [Chat]) async -> ProjectChats {
        let chats = chats(list)
        let queries = QueryObservations(cache: cache)
        queries.observe(chats.query)
        await until { chats.inColumn != nil }
        return chats
    }

    @Test("The first ten chats show, pinned ones first and counted")
    func cut() async throws {
        let pinned = [try chat("pin-2", projectID: "p-1", pinOrder: 2), try chat("pin-1", projectID: "p-1", pinOrder: 1)]
        let others = try (1...9).map { try chat("c-\($0)", projectID: "p-1") }
        let chats = await load(others + pinned)
        #expect(chats.inColumn?.map(\.id) == ["pin-1", "pin-2"] + (1...8).map { "c-\($0)" })
        #expect(chats.hasMoreThanColumn)
    }

    @Test("Ten chats need no Show all")
    func ten() async throws {
        let chats = await load(try (1...10).map { try chat("c-\($0)", projectID: "p-1") })
        #expect(chats.inColumn?.count == 10)
        #expect(!chats.hasMoreThanColumn)
    }

    @Test("Nothing shows before the first page is there")
    func loading() {
        #expect(chats([]).inColumn == nil)
        #expect(!chats([]).hasMoreThanColumn)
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
        #expect(chats.inColumn?.count == 1)
        #expect(item.filledChat(shown: chats.columnIDs(expanded: ["c-1"])) == "c-child")
        #expect(item.filledChat(shown: chats.columnIDs(expanded: [])) == "c-1")
        #expect(item.filledChat(shown: []) == nil)
    }

    @Test("A project opens with its page or a chat, and stays closed until another one opens")
    func follow() {
        let projects = ExpandedProjects()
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

    @Test("A tap on a project opens it and never closes it")
    func tap() {
        let projects = ExpandedProjects()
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
