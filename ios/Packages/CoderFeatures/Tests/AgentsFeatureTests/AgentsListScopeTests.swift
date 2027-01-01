import AgentsFeature
import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Observation
import QueryCache
import Testing

/// The list scoped to a project from the title menu (DECISIONS.md O8).
@MainActor
@Suite("Agents list project scope")
struct AgentsListScopeTests {
    final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func record(_ value: String) { lock.withLock { values.append(value) } }
        var all: [String] { lock.withLock { values } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = parseStamp("2026-06-15T12:00:00Z")
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    let project = makeProject(id: "p1", name: "Platform")
    let requests = Requests()
    let clock = Clock()

    private func makeModel(
        listed: [Chat],
        projectChats: [Chat],
        projects: [ChatProject]? = nil,
        projectsError: APIError? = nil,
        holdsProjectChats: Bool = false,
        scopeStore: ProjectScopeStore? = nil,
        organizations: [Organization] = [makeOrganization()]
    ) -> AgentsListModel {
        let requests = requests
        let projects = projects ?? [project]
        let models = decodeFixture(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ] as [String: Any])
        let service = AgentsListService(
            chats: { params, _ in
                requests.record("list \(params.queryString)")
                return listed
            },
            projectChats: { projectID, params, _ in
                requests.record("project \(projectID) \(params.queryString)")
                if holdsProjectChats { try await Task.sleep(for: .seconds(60)) }
                return projectChats
            },
            projects: {
                requests.record("projects")
                if let projectsError { throw projectsError }
                return projects
            },
            organizations: { organizations },
            models: { _ in models },
            watch: { AsyncStream { _ in } }
        )
        let clock = clock
        return AgentsListModel(
            cache: QueryCache(now: { clock.now }, sleep: { _ in }),
            service: service,
            currentUserID: "me",
            clock: { clock.now },
            scopeStore: scopeStore
        )
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitForProjects(_ model: AgentsListModel) async throws {
        for _ in 0..<200 where model.projectsAvailability == .loading {
            model.syncOrganizationQueries()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func store() -> ProjectScopeStore {
        ProjectScopeStore(defaults: UserDefaults(suiteName: "AgentsListScopeTests.\(UUID().uuidString)")!, namespace: "d.me")
    }

    @Test("A scoped list sends project_id with the unscoped list's q and keeps the filters (SPEC 8.1, row 29)")
    func scopedFetchSendsProjectAndFilters() async throws {
        let inProject = makeChat(id: "c1", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1", "has_unread": true])
        let model = makeModel(listed: [], projectChats: [inProject])
        model.start()
        model.selectQuickFilter(.unread)
        model.selectScope("p1")
        #expect(model.listKey == .chatProjectList(
            projectID: "p1", params: ChatListParams(chatStatus: .unread, sources: [.createdByMe])
        ))
        try await waitFor { model.chats?.isEmpty == false }
        #expect(requests.all.contains("project p1 archived:false has_unread:true source:created_by_me"))
        #expect(model.chats?.map(\.id) == ["c1"])
        #expect(model.quickFilter == .unread)
    }

    @Test("A scope keeps the default filters, and the filter badge counts filters only")
    func scopedDefaults() {
        let model = makeModel(listed: [], projectChats: [])
        model.selectScope("p1")
        #expect(model.params == AgentsListModel.defaultParams)
        #expect(model.filterCount == 0)
        #expect(!model.hasResultFilters)
    }

    @Test("Reset filters keeps the scope; All chats restores the full list")
    func resetKeepsScopeAndClearRestores() async throws {
        let plain = makeChat(id: "plain", updatedAt: "2026-06-15T11:00:00Z")
        let inProject = makeChat(id: "c1", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p1"])
        let model = makeModel(listed: [plain, inProject], projectChats: [inProject])
        model.start()
        model.groupBy = .chatStatus
        model.selectScope("p1")
        model.setPRStatus(.open, selected: true)
        model.resetFilters()
        #expect(model.projectID == "p1")
        #expect(model.params == AgentsListModel.defaultParams)

        model.selectScope(nil)
        #expect(model.listKey == .chatList(AgentsListModel.defaultParams))
        #expect(model.groupBy == .chatStatus)
        try await waitFor { model.chats?.count == 2 }
        #expect(model.chats?.map(\.id) == ["plain", "c1"])
    }

    @Test("A scoped list drops rows moved to another project and tags none (row 16)")
    func scopedListFiltersAndDoesNotTag() async throws {
        let stays = makeChat(id: "stays", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1"])
        let moved = makeChat(id: "moved", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p2"])
        let model = makeModel(listed: [], projectChats: [stays, moved])
        model.start()
        try await waitForProjects(model)
        model.selectScope("p1")
        try await waitFor { model.chats?.isEmpty == false }
        #expect(model.chats?.map(\.id) == ["stays"])
        let content = try #require(model.content(now: parseStamp("2026-06-15T12:00:00Z")))
        #expect(content.project(of: stays) == nil)
        #expect(model.scopedProject?.name == "Platform")
    }

    @Test("A narrow window lists all chats while a wide one keeps its project (DECISIONS O19)")
    func narrowWindowBesideAWideOne() async throws {
        let plain = makeChat(id: "plain", updatedAt: "2026-06-15T11:00:00Z")
        let inProject = makeChat(id: "c1", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p1"])
        let model = makeModel(listed: [plain, inProject], projectChats: [inProject])
        model.start()
        try await waitForProjects(model)
        model.selectScope("p1")
        try await waitFor { model.chats(in: nil)?.count == 2 && model.chats?.map(\.id) == ["c1"] }

        #expect(model.content(in: nil, now: parseStamp("2026-06-15T12:00:00Z"))?.project(of: inProject)?.id == "p1")
        #expect(model.listKey(in: nil) != model.listKey)
        #expect(model.projectID == "p1")
        #expect(ChatSearchModel(list: model, followsProject: false).searchProjectID == nil)
        #expect(ChatSearchModel(list: model, followsProject: false).recentChats.count == 2)
        #expect(ChatSearchModel(list: model).searchProjectID == "p1")
    }

    @Test("Switching scope shows the project's loaded chats at once (SPEC 8.1)")
    func scopedListStartsFromLoadedChats() async throws {
        let inProject = makeChat(id: "c1", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p1"])
        let other = makeChat(id: "other", updatedAt: "2026-06-15T11:00:00Z")
        let model = makeModel(listed: [other, inProject], projectChats: [], holdsProjectChats: true)
        model.start()
        try await waitFor { model.chats?.count == 2 }
        model.selectScope("p1")
        #expect(model.chats?.map(\.id) == ["c1"])
    }

    @Test("With none of the project's chats on the device, the list loads instead of showing No chats yet")
    func unknownProjectShowsSkeletonUntilFetched() async throws {
        let other = makeChat(id: "other", updatedAt: "2026-06-15T11:00:00Z")
        let model = makeModel(listed: [other], projectChats: [], holdsProjectChats: true)
        model.start()
        try await waitFor { model.chats?.count == 1 }
        model.selectScope("p1")
        #expect(model.chats == nil)
        #expect(model.content(now: clock.now) == nil)
    }

    @Test("A project with no chats is empty once its first page arrives")
    func emptyProjectIsEmptyAfterFetch() async throws {
        let other = makeChat(id: "other", updatedAt: "2026-06-15T11:00:00Z")
        let model = makeModel(listed: [other], projectChats: [])
        model.start()
        try await waitFor { model.chats?.count == 1 }
        model.selectScope("p1")
        try await waitFor { model.chats != nil }
        #expect(model.chats == [])
        #expect(model.content(now: clock.now)?.isEmpty == true)
    }

    @Test("Switching scope, both ways and between projects, does not refetch the unscoped list")
    func switchingKeepsTheUnscopedList() async throws {
        let other = makeChat(id: "other", updatedAt: "2026-06-15T11:00:00Z")
        let model = makeModel(listed: [other], projectChats: [])
        model.start()
        try await waitFor { model.chats?.count == 1 }
        let listFetches = { self.requests.all.filter { $0.hasPrefix("list ") }.count }
        #expect(listFetches() == 1)
        model.selectScope("p1")
        try await waitFor { model.chats != nil }
        model.selectScope("p2")
        try await waitFor { model.chats != nil }
        model.selectScope(nil)
        #expect(model.chats?.map(\.id) == ["other"])
        try await Task.sleep(for: .milliseconds(50))
        #expect(listFetches() == 1)
        #expect(requests.all.filter { $0.hasPrefix("project ") }.count == 2)
    }

    @Test("Fetched project chats merge with loaded ones newest first; the loaded copy wins")
    func scopedListMerges() async throws {
        let listedCopy = makeChat(id: "c1", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p1", "title": "Fresh"])
        let fetchedCopy = makeChat(id: "c1", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p1", "title": "Stale"])
        let older = makeChat(id: "c0", updatedAt: "2026-06-10T10:00:00Z", extra: ["project_id": "p1"])
        let newer = makeChat(id: "c2", updatedAt: "2026-06-15T11:30:00Z", extra: ["project_id": "p1"])
        let model = makeModel(listed: [listedCopy], projectChats: [newer, fetchedCopy, older])
        model.start()
        try await waitFor { model.chats?.count == 1 }
        model.selectScope("p1")
        try await waitFor { model.chats?.count == 3 }
        #expect(model.chats?.map(\.id) == ["c2", "c1", "c0"])
        #expect(model.chats?.first { $0.id == "c1" }?.title == "Fresh")
    }

    @Test("Unscoped, the list tags project chats")
    func unfilteredListTagsProjectChats() async throws {
        let inProject = makeChat(id: "c1", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1", "has_unread": true])
        let model = makeModel(listed: [inProject], projectChats: [])
        model.start()
        try await waitForProjects(model)
        try await waitFor { model.chats != nil }
        let content = try #require(model.content(now: parseStamp("2026-06-15T12:00:00Z")))
        #expect(content.allSections.flatMap(\.chats).map(\.id) == ["c1"])
        #expect(content.project(of: inProject)?.name == "Platform")
    }

    @Test("A removed project returns the list to All chats, with its label for the message (row 14)")
    func goneProjectClearsScope() async throws {
        let store = store()
        let model = makeModel(listed: [], projectChats: [], scopeStore: store)
        model.start()
        try await waitForProjects(model)
        model.selectScope("p1")
        #expect(model.reconcileScope() == nil)
        model.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [] }
        #expect(model.reconcileScope() == "Platform")
        #expect(model.projectID == nil)
        #expect(model.params == AgentsListModel.defaultParams)
        #expect(store.scope == nil)
        #expect(store.recentIDs.isEmpty)
    }

    @Test("A renamed project keeps the scope under its new name (row 15)")
    func renamedProjectKeepsScope() async throws {
        let store = store()
        let model = makeModel(listed: [], projectChats: [], scopeStore: store)
        model.start()
        try await waitForProjects(model)
        model.selectScope("p1")
        model.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [makeProject(id: "p1", name: "Renamed")] }
        #expect(model.reconcileScope() == nil)
        #expect(model.scopeLabel == "Renamed")
        #expect(store.scope?.label == "Renamed")
    }

    @Test("Relaunch restores the scope and shows its stored label before projects load (row 27)")
    func restoresScope() {
        let store = store()
        store.setScope(.init(projectID: "p1", label: "Platform"))
        store.recordChosen("p1")
        let model = makeModel(listed: [], projectChats: [], scopeStore: store)
        #expect(model.projectID == "p1")
        #expect(model.recentProjectIDs == ["p1"])
        #expect(model.scopeMenu(capacity: 8).title == "Platform")
        #expect(model.listKey == .chatProjectList(projectID: "p1", params: AgentsListModel.defaultParams))
    }

    @Test("Opening the menu refetches projects older than a minute, once")
    func menuRefetchIsBounded() async throws {
        let model = makeModel(listed: [], projectChats: [])
        model.start()
        try await waitForProjects(model)
        let count = { requests.all.filter { $0 == "projects" }.count }
        #expect(count() == 1)
        model.refreshProjectsIfStale()
        model.refreshProjectsIfStale()
        try await Task.sleep(for: .milliseconds(50))
        #expect(count() == 1)
        clock.advance(61)
        model.refreshProjectsIfStale()
        model.refreshProjectsIfStale()
        try await waitFor { count() == 2 && !model.cache.state(.chatProjects).isFetching }
        model.refreshProjectsIfStale()
        try await Task.sleep(for: .milliseconds(50))
        #expect(count() == 2)
    }

    @Test("Without the projects route the title is Agents and there is no menu (row 1)")
    func projectsRouteMissing() async throws {
        let model = makeModel(listed: [], projectChats: [], projectsError: .http(status: 404, response: nil, body: nil))
        model.start()
        try await waitForProjects(model)
        let menu = model.scopeMenu(capacity: 8)
        #expect(menu.availability == .unavailable)
        #expect(menu.title == "Agents")
    }

    @Test("A failed project list offers Retry; the title stays All chats (row 2)")
    func projectsFailed() async throws {
        let model = makeModel(listed: [], projectChats: [], projectsError: .http(status: 500, response: nil, body: nil))
        model.start()
        try await waitForProjects(model)
        let menu = model.scopeMenu(capacity: 8)
        #expect(menu.availability == .failed)
        #expect(menu.title == "All chats")
        #expect(menu.rows.isEmpty)
    }

    @Test("Zero projects: All chats and New project only (row 3)")
    func zeroProjects() async throws {
        let model = makeModel(listed: [], projectChats: [], projects: [])
        model.start()
        try await waitForProjects(model)
        let menu = model.scopeMenu(capacity: 8)
        #expect(menu.availability == .loaded)
        #expect(menu.rows.isEmpty && !menu.showsAllProjects && menu.projectCount == 0)
        #expect(menu.canCreateProject)
    }

    @Test("The title menu observes only the lists it shows, not every cache key")
    func menuObservesItsLists() async throws {
        let listed = [makeChat(id: "a", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1", "has_unread": true])]
        let model = makeModel(listed: listed, projectChats: [], projects: [project])
        model.start()
        try await waitForProjects(model)
        model.selectScope("p1")
        try await waitFor { model.chats?.count == 1 }
        final class Fired: @unchecked Sendable { var value = false }
        let fired = Fired()
        withObservationTracking {
            _ = model.scopeMenu(capacity: 8)
        } onChange: { fired.value = true }
        model.cache.setData(.chatEntity(chatID: "other"), as: Int.self) { _ in 1 }
        model.cache.setData(.chatList(ChatListParams(archived: true)), as: ChatPages.self) { _ in ChatPages(pages: [listed], pageParams: [0]) }
        #expect(!fired.value)
        #expect(model.scopeMenu(capacity: 8).allChatsHasUnread)
    }

    @Test("Menu marks, the title dot and All projects' dot come from loaded chats (rows 8, 18, 19)")
    func menuMarks() async throws {
        let projects = (0..<5).map { makeProject(id: "p\($0)", name: "Project \($0)") }
        let listed = [
            makeChat(id: "a", status: "running", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p0"]),
            makeChat(id: "b", updatedAt: "2026-06-15T10:00:00Z", extra: ["project_id": "p4", "has_unread": true]),
        ]
        let model = makeModel(listed: listed, projectChats: [], projects: projects)
        model.start()
        try await waitForProjects(model)
        try await waitFor { model.chats?.count == 2 }
        var menu = model.scopeMenu(capacity: 4)
        #expect(menu.rows.map(\.id) == ["p0", "p1", "p2"])
        #expect(menu.rows.first?.activity == .working)
        #expect(menu.showsAllProjects && menu.projectCount == 5)
        #expect(menu.hiddenHaveUnread)
        #expect(menu.allChatsHasUnread)
        #expect(!menu.hasUnreadElsewhere)

        model.selectScope("p3")
        menu = model.scopeMenu(capacity: 4)
        #expect(menu.rows.map(\.id) == ["p0", "p1", "p3"])
        #expect(menu.title == "Project 3")
        #expect(menu.hasUnreadElsewhere)

        model.selectScope("p4")
        menu = model.scopeMenu(capacity: 4)
        #expect(menu.rows.map(\.id) == ["p0", "p3", "p4"])
        #expect(!menu.hasUnreadElsewhere)
        #expect(!menu.hiddenHaveUnread)
    }

    @Test("The All projects sheet searches labels and groups by organization (SPEC 7)")
    func allProjectsSections() async throws {
        let projects = [
            makeProject(id: "a", name: "Platform API"),
            makeProject(id: "b", name: "Dashboard"),
        ]
        let model = makeModel(listed: [], projectChats: [], projects: projects)
        model.start()
        try await waitForProjects(model)
        #expect(model.allProjectsSections(search: "").map { $0.rows.map(\.id) } == [["a", "b"]])
        #expect(model.allProjectsSections(search: "").first?.title == nil)
        #expect(model.allProjectsSections(search: "api").flatMap(\.rows).map(\.id) == ["a"])
        #expect(model.allProjectsSections(search: "zzz").isEmpty)
    }

    @Test("With two organizations the sheet heads each group with its organization's name")
    func allProjectsSectionsByOrganization() async throws {
        let projects = [
            makeProject(id: "a", name: "Platform", organizationID: "o1"),
            makeProject(id: "b", name: "Platform", organizationID: "o2"),
            makeProject(id: "c", name: "Docs", organizationID: "o1"),
        ]
        let organizations = [
            makeOrganization(id: "o1", name: "acme", displayName: "Acme"),
            makeOrganization(id: "o2", name: "labs", displayName: ""),
        ]
        let model = makeModel(listed: [], projectChats: [], projects: projects, organizations: organizations)
        model.start()
        try await waitForProjects(model)
        try await waitFor { model.showsOrganizations }
        let sections = model.allProjectsSections(search: "")
        #expect(sections.map(\.title) == ["Acme", "labs"])
        #expect(sections.map { $0.rows.map(\.label) } == [["Platform (Acme)", "Docs"], ["Platform (labs)"]])
    }
}
