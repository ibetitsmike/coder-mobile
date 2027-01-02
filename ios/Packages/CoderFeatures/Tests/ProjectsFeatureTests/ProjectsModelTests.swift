import CoderAPI
import CoderModels
import DesignKit
import Foundation
import QueryCache
import SkillsKit
import Testing
@testable import ProjectsFeature

// MARK: - ProjectsListModel tabs and sections

@MainActor
@Suite("Projects list tabs, order and activity")
struct ProjectsListSectionsTests {
    private static let mine = "user-me"

    private static func summaryPins(cache: QueryCache, summaries: @escaping @Sendable () throws -> [ChatProjectSummary]) -> ProjectPins {
        ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: { try summaries() },
            pin: { _, _ in },
            unpin: { _, _ in },
            reorder: { _ in }
        ))
    }

    private static func ago(_ seconds: TimeInterval) -> Timestamp {
        timestamp(referenceNow.addingTimeInterval(-seconds))
    }

    @Test("Each tab leads with its pinned projects in pin order, then the others by last activity, then name")
    func tabsAndOrder() async throws {
        let projects = [
            try project("p-old", ownerID: Self.mine, name: "Old"),
            try project("p-new", ownerID: Self.mine, name: "New"),
            try project("p-idle-b", ownerID: Self.mine, name: "beta"),
            try project("p-idle-a", ownerID: Self.mine, name: "Alpha"),
            try project("p-pin-2", ownerID: Self.mine, name: "Pinned two"),
            try project("p-pin-1", ownerID: Self.mine, name: "Pinned one"),
            try project("p-hers", ownerID: "user-her", name: "Hers"),
            try project("p-hers-pin", ownerID: "user-her", name: "Hers pinned"),
        ]
        let summaries = [
            ChatProjectSummary(projectID: "p-old", ownChatCount: 1, lastActivityAt: Self.ago(3_600)),
            ChatProjectSummary(projectID: "p-new", ownChatCount: 1, lastActivityAt: Self.ago(60)),
            ChatProjectSummary(projectID: "p-idle-b"),
            ChatProjectSummary(projectID: "p-idle-a"),
            ChatProjectSummary(projectID: "p-pin-2", pinned: true, pinOrder: 4, lastActivityAt: Self.ago(10)),
            ChatProjectSummary(projectID: "p-pin-1", pinned: true, pinOrder: 2),
            ChatProjectSummary(projectID: "p-hers"),
            ChatProjectSummary(projectID: "p-hers-pin", pinned: true, pinOrder: 3),
        ]
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: projects), currentUserID: Self.mine,
            pins: Self.summaryPins(cache: cache) { summaries }
        )
        list.start()
        await until { !list.isLoading }

        let yours = list.sections(for: .yours)
        #expect(yours.map(\.kind) == [.pinned, .projects])
        #expect(yours.map(\.title) == ["Pinned", ""])
        #expect(yours[0].rows.map(\.id) == ["p-pin-1", "p-pin-2"])
        #expect(yours[0].rows.allSatisfy { $0.isPinned })
        // Without activity, names sort case-insensitively.
        #expect(yours[1].rows.map(\.id) == ["p-new", "p-old", "p-idle-a", "p-idle-b"])
        #expect(yours[1].rows[0].lastActivityAt == Self.ago(60).date)

        let shared = list.sections(for: .shared)
        #expect(shared.map(\.kind) == [.pinned, .projects])
        #expect(shared.map { $0.rows.map(\.id) } == [["p-hers-pin"], ["p-hers"]])


        #expect(list.groups.map(\.title) == ["My projects", "Shared with me"])
        #expect(list.groups.map { $0.rows.map(\.id) } == [
            ["p-pin-1", "p-pin-2", "p-new", "p-old", "p-idle-a", "p-idle-b"], ["p-hers-pin", "p-hers"],
        ])
    }

    @Test("A project is in the tab of its owner only, and in none until the list loads")
    func tabOfProject() async throws {
        let projects = [
            try project("p-mine", ownerID: Self.mine, name: "Mine"),
            try project("p-hers", ownerID: "user-her", name: "Hers"),
        ]
        let list = ProjectsListModel(cache: QueryCache(sleep: { _ in }), service: makeService(projects: projects), currentUserID: Self.mine)
        #expect(list.tab(of: "p-mine") == nil)
        list.start()
        await until { !list.isLoading }
        #expect(list.tab(of: "p-mine") == .yours)
        #expect(list.tab(of: "p-hers") == .shared)
        #expect(list.tab(of: "p-gone") == nil)
    }

    @Test("A tab with no projects has no sections, so it shows the web's empty state")
    func emptyTab() async throws {
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: [try project("p-1", ownerID: Self.mine)]), currentUserID: Self.mine,
            pins: Self.summaryPins(cache: cache) { [ChatProjectSummary(projectID: "p-1")] }
        )
        list.start()
        await until { !list.isLoading }
        #expect(list.sections(for: .yours).count == 1)
        #expect(list.sections(for: .shared).isEmpty)
    }

    @Test("Without the summaries route the rows take the loaded chats' activity, by name, with no error")
    func withoutSummaries() async throws {
        let projects = [
            try project("p-b", ownerID: Self.mine, name: "Bravo"),
            try project("p-a", ownerID: Self.mine, name: "alpha"),
            try project("p-c", ownerID: Self.mine, name: "Charlie"),
            try project("p-d", ownerID: Self.mine, name: "Delta"),
            try project("p-e", ownerID: Self.mine, name: "Echo"),
            try project("p-hers", ownerID: "user-her", name: "Hers"),
        ]
        let cache = QueryCache(sleep: { _ in })
        let known = ChatList()
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: projects), currentUserID: Self.mine, knownChats: { known.chats },
            pins: Self.summaryPins(cache: cache) { throw APIError.http(status: 404, response: nil, body: nil) }
        )
        list.start()
        await until { !list.isLoading }
        #expect(list.loadError == nil)

        known.chats = [
            try chat("c-run", projectID: "p-a", status: "running"),
            try chat("c-action", projectID: "p-b", status: "requires_action"),
            try chat("c-run-b", projectID: "p-b", status: "running"),
            try chat("c-unread", projectID: "p-c", hasUnread: true),
            try chat("c-read", projectID: "p-c"),
            try chat("c-read-d", projectID: "p-d"),
            try chat("c-archived", projectID: "p-e", status: "running", archived: true),
            try chat("c-child", projectID: "p-e", status: "running", parentChatID: "c-run"),
            try chat("c-theirs", ownerID: "user-her", projectID: "p-e", status: "running"),
        ]
        let rows = list.sections(for: .yours).flatMap(\.rows)
        #expect(list.sections(for: .yours).map(\.kind) == [.projects])
        #expect(rows.map(\.id) == ["p-a", "p-b", "p-c", "p-d", "p-e"])
        #expect(rows.map(\.activity) == [.thinking, .needsAttention, .unread(1), .read(1), .noChats])
        #expect(rows.allSatisfy { $0.lastActivityAt == nil && !$0.isPinned })
        #expect(list.sections(for: .shared).flatMap(\.rows).map(\.id) == ["p-hers"])
    }

    @Test("Loaded activity marks an idle chat waiting for an answer as needs attention")
    func loadedActivityWaitingForAnswer() throws {
        let cache = QueryCache(sleep: { _ in })
        let projects = [try project("p-1", ownerID: Self.mine)]
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
        var waiting = try chat("c-1", projectID: "p-1", status: "waiting")
        waiting.forkActivity = try decodeJSON(Chat.ForkChatActivity.self, ["waits_for_answer": true])
        let knownWaiting = waiting
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: projects), currentUserID: Self.mine, knownChats: { [knownWaiting] }
        )
        #expect(list.sections(for: .yours).flatMap(\.rows).map(\.activity) == [.needsAttention])
    }

    @Test("Another summaries error shows the load error, and Retry loads both")
    func summariesError() async throws {
        final class Attempts: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        let attempts = Attempts()
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: [try project("p-1", ownerID: Self.mine)]), currentUserID: Self.mine,
            pins: Self.summaryPins(cache: cache) {
                if attempts.next() == 1 { throw APIError.http(status: 500, response: nil, body: nil) }
                return [ChatProjectSummary(projectID: "p-1", ownUnreadCount: 2)]
            }
        )
        list.start()
        await until { list.loadError != nil }
        #expect(list.sections(for: .yours).isEmpty)
        list.retry()
        await until { list.loadError == nil && !list.isLoading }
        #expect(list.sections(for: .yours).flatMap(\.rows).map(\.activity) == [.unread(2)])
    }

    @Test("Activity follows the web's precedence, and the row describes itself as the web's card does")
    func activityAndDescription() throws {
        func summary(_ attention: Bool, _ running: Bool, _ unread: Int, _ chats: Int) -> ChatProjectSummary {
            ChatProjectSummary(projectID: "p", ownChatCount: chats, ownUnreadCount: unread, ownRunning: running, ownNeedsAttention: attention)
        }
        #expect(ProjectsListModel.activity(summary(true, true, 2, 3)) == .needsAttention)
        #expect(ProjectsListModel.activity(summary(false, true, 2, 3)) == .thinking)
        #expect(ProjectsListModel.activity(summary(false, false, 2, 3)) == .unread(2))
        #expect(ProjectsListModel.activity(summary(false, false, 0, 3)) == .read(3))
        #expect(ProjectsListModel.activity(summary(false, false, 0, 0)) == .noChats)
        #expect([ProjectsListModel.Activity.needsAttention, .thinking, .unread(2), .read(3), .noChats].map(ProjectsListModel.label)
            == ["Needs attention", "Thinking", "2 unread", "3 read", "No chats"])

        let mineOnly = try project("p-1", members: (1, 0, false))
        let pinned = ProjectsListModel.Row(project: mineOnly, activity: .unread(1), lastActivityAt: referenceNow.addingTimeInterval(-300), isPinned: true)
        let described = ProjectsListModel.describe(pinned, now: referenceNow)
        #expect(described.hasPrefix("Pinned. 1 unread chat. Only you. Last activity "))
        #expect(described.hasSuffix("."))
        let plain = ProjectsListModel.Row(project: try project("p-2"), activity: .read(2), lastActivityAt: nil)
        // An older server sends no member counts, so the row names none.
        #expect(ProjectsListModel.describe(plain, now: referenceNow) == "2 read chats.")
    }

    @Test("Members read \"Only you\", else formatProjectMembers with Everyone named first")
    func members() throws {
        #expect(ProjectsListModel.members(try project("p", members: (1, 0, false))) == "Only you")
        #expect(ProjectsListModel.members(try project("p", members: (1, 1, false))) == "1 member, 1 group")
        #expect(ProjectsListModel.members(try project("p", members: (3, 0, false))) == "3 members")
        #expect(ProjectsListModel.members(try project("p", members: (4, 1, true))) == "Everyone, 4 members")
        #expect(ProjectsListModel.members(try project("p", members: (4, 3, true))) == "Everyone, 4 members, 2 groups")
        #expect(ProjectsListModel.members(try project("p")) == nil)
    }

    @Test("Edit opens only with update permission; a delete from the list invalidates and toasts")
    func editAndDelete() async throws {
        let log = CallLog()
        let editable = try project("p-1", ownerID: Self.mine)
        let readOnly = try project("p-2", ownerID: Self.mine, canUpdate: false, canDelete: false)
        var service = makeService(log: log, projects: [editable, readOnly])
        service.delete = { log.append("delete \($0.id)") }
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(cache: cache, service: service, currentUserID: Self.mine)
        list.start()
        await until { !list.isLoading }

        list.presentEditForm(readOnly)
        #expect(list.form == nil)
        list.presentEditForm(editable)
        #expect(list.form?.isCreate == false)

        let before = log.calls.filter { $0 == "projects" }.count
        #expect(await list.delete(editable))
        #expect(log.calls.contains("delete p-1"))
        #expect(list.toast?.text == "Project deleted")
        await until { log.calls.filter { $0 == "projects" }.count > before }
    }
}

// MARK: - Project pins

@MainActor
@Suite("Project pins in Manage projects and the project page")
struct ProjectPinsTests {
    /// A server that keeps the pins it is sent.
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        private var summaries = [
            ChatProjectSummary(projectID: "p-2", pinned: true, pinOrder: 3),
            ChatProjectSummary(projectID: "p-shared", pinned: true, pinOrder: 5),
        ]
        var reorderFails = false
        var all: [String] { lock.withLock { values } }
        var current: [ChatProjectSummary] { lock.withLock { summaries } }

        func pin(_ id: String, _ pinned: Bool) {
            lock.withLock {
                values.append("\(pinned ? "pin" : "unpin") \(id)")
                let order = pinned ? (summaries.map(\.pinOrder).max() ?? 0) + 1 : 0
                summaries.removeAll { $0.projectID == id }
                summaries.append(ChatProjectSummary(projectID: id, pinned: pinned, pinOrder: order))
            }
        }

        func reorder(_ ids: [String]) throws {
            try lock.withLock {
                values.append("reorder \(ids.joined(separator: ","))")
                if reorderFails { throw Failure() }
                for (position, id) in ids.enumerated() {
                    if let index = summaries.firstIndex(where: { $0.projectID == id }) { summaries[index].pinOrder = position + 1 }
                }
            }
        }
    }

    private struct Failure: Error {}

    private func pins(cache: QueryCache, calls: Calls) -> ProjectPins {
        ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: { calls.current },
            pin: { _, id in calls.pin(id, true) },
            unpin: { _, id in calls.pin(id, false) },
            reorder: { try calls.reorder($0) }
        ))
    }

    private func started(_ calls: Calls, projects more: [ChatProject] = []) async throws -> ProjectsListModel {
        let mine = "user-me"
        let projects = more + [
            try project("p-1", ownerID: mine, organizationID: "org-a", name: "One"),
            try project("p-2", ownerID: mine, organizationID: "org-a", name: "Two"),
            try project("p-shared", ownerID: "user-her", organizationID: "org-a", name: "Hers"),
        ]
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(
            cache: cache, service: makeService(projects: projects, organizations: [try organization("org-a", name: "Alpha")]),
            currentUserID: mine, pins: pins(cache: cache, calls: calls)
        )
        list.start()
        await until { list.projects != nil && list.organizations != nil && list.canPin }
        return list
    }

    @Test("Pinned projects lead their tab in pin order and leave the other section")
    func pinnedSection() async throws {
        let list = try await started(Calls())
        #expect(list.sections(for: .yours).map(\.kind) == [.pinned, .projects])
        #expect(list.sections(for: .yours)[0].rows.map(\.id) == ["p-2"])
        #expect(list.sections(for: .yours)[0].rows.allSatisfy { $0.isPinned })
        #expect(list.sections(for: .yours)[1].rows.map(\.id) == ["p-1"])
        #expect(list.sections(for: .yours)[1].rows.allSatisfy { !$0.isPinned })
        #expect(list.sections(for: .shared).map { $0.rows.map(\.id) } == [["p-shared"]])
    }

    @Test("Pin, unpin and move update the list at once; a failed move rolls back with the web's toast")
    func pinAndMove() async throws {
        let calls = Calls()
        let list = try await started(calls)
        let one = try #require(list.projects?.first { $0.id == "p-1" })
        list.setPinned(one, true)
        await until { calls.all.contains("pin p-1") }
        #expect(list.sections(for: .yours)[0].rows.map(\.id) == ["p-2", "p-1"])

        // The shared pin between them in the pin order stays in place.
        list.movePinned("p-1", by: -1)
        await until { calls.all.contains("reorder p-1,p-shared,p-2") }
        await until { list.sections(for: .yours)[0].rows.map(\.id) == ["p-1", "p-2"] }
        list.movePinned("p-1", by: -1)
        #expect(calls.all.count == 2)

        calls.reorderFails = true
        list.movePinned("p-1", by: 1)
        await until { list.toast != nil }
        #expect(list.toast?.style == .error)
        #expect(list.toast?.text == "Failed to reorder pinned projects.")
        #expect(calls.all.contains("reorder p-2,p-shared,p-1"))
    }

    @Test("A shared project moves among the shared pins while the tab is still yours")
    func moveShared() async throws {
        let calls = Calls()
        let list = try await started(calls, projects: [try project("p-shared-2", ownerID: "user-her", organizationID: "org-a", name: "Hers too")])
        let second = try #require(list.projects?.first { $0.id == "p-shared-2" })
        list.setPinned(second, true)
        await until { calls.all.contains("pin p-shared-2") }
        list.movePinned("p-shared-2", by: -1)
        await until { list.groups.last?.rows.map(\.id) == ["p-shared-2", "p-shared"] }
        // The rows move before the request goes out.
        await until { calls.all.contains { $0.hasPrefix("reorder") } }
        #expect(calls.all.filter { $0.hasPrefix("reorder") }.count == 1)
    }

    @Test("The project page pins and unpins its project")
    func pagePin() async throws {
        let calls = Calls()
        let cache = QueryCache(sleep: { _ in })
        let service = makeService(projects: [try project("p-1", ownerID: "user-me", organizationID: "org-a", name: "One")])
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: service, currentUserID: "user-me", pins: pins(cache: cache, calls: calls))
        page.start()
        await until { page.project != nil && page.canPin }
        #expect(!page.isPinned)
        page.togglePin()
        await until { calls.all.contains("pin p-1") }
        #expect(page.isPinned)
        await until { page.toast?.text == "Project pinned" }
        page.togglePin()
        await until { calls.all.contains("unpin p-1") }
        await until { page.toast?.text == "Project unpinned" }
    }
}

// MARK: - ProjectFormModel

@MainActor
@Suite("Project form")
struct ProjectFormTests {
    func startedList() async throws -> (QueryCache, ProjectsListModel) {
        let service = makeService(organizations: [try organization("org-a", name: "Alpha", isDefault: true)])
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(cache: cache, service: service, currentUserID: "user-me")
        list.start()
        await until { list.projects != nil && list.organizations != nil }
        return (cache, list)
    }

    @Test("A create form saves once it has a name and a valid organization")
    func create() async throws {
        let (_, list) = try await startedList()
        let form = list.makeCreateForm()
        #expect(form.isCreate)
        #expect(form.organizationID == "org-a")
        #expect(!form.canSave)

        form.name = "My project"
        #expect(form.canSave)
        #expect(form.error(for: .name) == nil)
    }

    @Test("A too long name errors before the field is touched")
    func tooLong() async throws {
        let (_, list) = try await startedList()
        let form = list.makeCreateForm()
        form.name = String(repeating: "a", count: 65)
        // The web shows the length counter as the error before the field is
        // touched (formUtils.ts getFormHelpers), and it wins over the Yup
        // message after touching too; the Yup text only drives form validity.
        #expect(form.error(for: .name) == "This cannot be longer than 64 characters. (65/64)")
        #expect(!form.canSave)
    }

    @Test("The length counter shows within 30 characters of the limit")
    func counter() async throws {
        let (_, list) = try await startedList()
        let form = list.makeCreateForm()
        form.name = String(repeating: "a", count: 40)
        #expect(form.lengthCounter(for: .name) == "This cannot be longer than 64 characters. (40/64)")
        #expect(form.lengthCounter(for: .description) == nil)
    }

    @Test("Project chats fail without a retry, as the web's projectChats (chats.ts:1399-1423)")
    func chatsDoNotRetry() async throws {
        let delays = CallLog()
        let cache = QueryCache(sleep: { delays.append("\($0)") })
        let log = CallLog()
        var service = makeService()
        service.chats = { _, _, _ in
            log.append("chats")
            throw URLError(.timedOut)
        }
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: service, currentUserID: "user-me")
        page.start()
        for _ in 0..<2000 where page.chatsState.status != .error { await Task.yield() }
        #expect(page.chatsState.status == .error)
        #expect(log.calls == ["chats"])
        #expect(delays.calls.isEmpty)
    }

    @Test("The organization row shows for several organizations or the multiple_organizations entitlement")
    func organizationRow() async throws {
        let cache = QueryCache(sleep: { _ in })
        let alpha = try organization("org-a", name: "Alpha", isDefault: true)
        let beta = try organization("org-b", name: "Beta")
        cache.setData(.organizations, as: [Organization].self) { _ in [alpha] }
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: makeService(), currentUserID: "user-me")
        #expect(!page.showsOrganization)
        cache.setData(.entitlements, as: Entitlements.self) { _ in
            Entitlements(features: ["multiple_organizations": Feature(entitlement: .gracePeriod, enabled: true)], hasLicense: true)
        }
        #expect(page.showsOrganization)
        cache.setData(.entitlements, as: Entitlements.self) { _ in .unlicensed }
        cache.setData(.organizations, as: [Organization].self) { _ in [alpha, beta] }
        #expect(page.showsOrganization)
    }

    @Test("A chat row's cost badge needs aibridge and shows the cost tree's total (ProjectChatRow.tsx:51-76)")
    func chatCostBadge() async throws {
        let cache = QueryCache(sleep: { _ in })
        let log = CallLog()
        var service = makeService()
        service.cost = { id in
            log.append("cost \(id)")
            return ChatCost(chatID: id, totalCostMicros: 1_122_804, requestCount: 34, unpricedRequestCount: 2)
        }
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: service, currentUserID: "user-me")
        let child = try chat("c-2", parentChatID: "c-1")
        #expect(page.costBadge(for: child) == nil)
        await page.observeCost(of: child)
        #expect(log.calls.isEmpty)

        cache.setData(.entitlements, as: Entitlements.self) { _ in
            Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: true)], hasLicense: true)
        }
        let task = Task { await page.observeCost(of: child) }
        for _ in 0..<200 { await Task.yield() }
        #expect(log.calls == ["cost c-1"])
        #expect(page.costBadge(for: child) == .value("$1.12", note: .incomplete(unpricedRequestCount: 2)))
        task.cancel()

        service.cost = { _ in throw URLError(.badServerResponse) }
        let failing = ProjectPageModel(projectID: "p-1", cache: cache, service: service, currentUserID: "user-me")
        let other = try chat("c-9")
        let failed = Task { await failing.observeCost(of: other) }
        for _ in 0..<200 { await Task.yield() }
        #expect(failing.costBadge(for: other) == nil)
        failed.cancel()
    }

    @Test("An edit form that only changes whitespace cannot save")
    func unchangedEdit() async throws {
        let cache = QueryCache(sleep: { _ in })
        let existing = try project("p-1", name: "Alpha")
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in [existing] }
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: makeService(), currentUserID: "user-me")
        let form = try #require(page.makeEditForm())
        #expect(!form.canSave)

        form.name = " Alpha "
        #expect(!form.canSave)
        form.name = "Beta"
        #expect(form.canSave)
    }

    @Test("Submitting a create form sends trimmed values to the organization")
    func submitCreate() async throws {
        let log = CallLog()
        let created = try project("p-new", name: "Trimmed Project")
        let service = makeService(
            log: log,
            organizations: [try organization("org-a", name: "Alpha", isDefault: true)],
            createdProject: created
        )
        let cache = QueryCache(sleep: { _ in })
        let list = ProjectsListModel(cache: cache, service: service, currentUserID: "user-me")
        list.start()
        await until { list.organizations != nil }

        let form = list.makeCreateForm()
        form.name = "  Trimmed Project  "
        form.description = "  Some description  "
        form.icon = "  /emojis/1f6e0.png  "
        let saved = try #require(await form.submit())
        #expect(saved.id == "p-new")
        #expect(log.calls.last == "create org-a Trimmed Project Some description /emojis/1f6e0.png")
    }

    @Test("A picked icon replaces the field and clears the server's icon error")
    func pickSetsIconAndClearsError() async throws {
        var service = makeService(organizations: [try organization("org-a", name: "Alpha", isDefault: true)])
        service.create = { _, _ in
            throw APIError.http(status: 400, response: APIErrorResponse(
                message: "Validation failed.", validations: [ValidationError(field: "icon", detail: "icon is invalid")]
            ), body: nil)
        }
        let failing = ProjectsListModel(cache: QueryCache(sleep: { _ in }), service: service, currentUserID: "user-me")
        failing.start()
        await until { failing.organizations != nil }
        let rejected = failing.makeCreateForm()
        rejected.name = "Project"
        rejected.icon = "/icon/missing.svg"
        #expect(await rejected.submit() == nil)
        #expect(rejected.error(for: .icon) == "icon is invalid")

        rejected.pickIcon("/emojis/1f44b-1f3fd.png")
        #expect(rejected.icon == "/emojis/1f44b-1f3fd.png")
        #expect(rejected.error(for: .icon) == nil)
        #expect(rejected.canSave)
    }

    @Test("A picked icon replaces a too long value, so its length error goes")
    func pickedValueCountsTowardLimit() async throws {
        let (_, list) = try await startedList()
        let form = list.makeCreateForm()
        form.name = "Project"
        form.icon = "https://icons.example.org/" + String(repeating: "a", count: 239)
        #expect(form.error(for: .icon) == "This cannot be longer than 256 characters. (265/256)")
        #expect(!form.canSave)
        form.pickIcon("/emojis/1f3f4-e0067-e0062-e0065-e006e-e0067-e007f.png")
        #expect(form.error(for: .icon) == nil)
        #expect(form.lengthCounter(for: .icon) == nil)
        #expect(form.canSave)
    }
}

// MARK: - ProjectAccessEntry

@Suite("Project access entries")
struct ProjectAccessEntryTests {
    func aclWith(owner: MinimalUser, users: [ChatProjectUser], groups: [ChatProjectGroup]) throws -> ChatProjectACL {
        try decodeJSON(ChatProjectACL.self, [
            "owner": ["id": owner.id, "username": owner.username, "name": owner.name ?? ""],
            "users": users.map { user in
                var object: [String: Any] = ["id": user.id, "username": user.username, "role": user.role.rawValue]
                object["name"] = user.name ?? ""
                return object
            },
            "groups": groups.map { group in
                [
                    "id": group.id, "name": group.name, "display_name": group.displayName,
                    "organization_id": "org-a", "members": [[String: Any]](), "total_member_count": 5,
                    "avatar_url": "", "quota_allowance": 0, "source": "user",
                    "organization_name": "org-a", "organization_display_name": "Alpha", "role": group.role.rawValue,
                ] as [String: Any]
            },
        ])
    }

    @Test("The owner comes first, then users and groups sorted by name")
    func ordering() throws {
        let value = try aclWith(
            owner: minimalUser("u-owner", username: "owner", name: "Owner Person"),
            users: [
                try aclUser("u-2", username: "carol", name: "carol"),
                try aclUser("u-1", username: "bob", name: "Bob"),
            ],
            groups: [
                try aclGroup("g-2", name: "writers", displayName: "Writers"),
                try aclGroup("g-1", name: "designers", displayName: "Designers"),
            ]
        )
        let entries = ProjectAccessEntry.entries(value)
        #expect(entries.map(\.name) == ["Owner Person", "Bob", "carol", "Designers", "Writers"])
        #expect(entries[0].kind == .owner)
        #expect(entries[1].role == .use)
        #expect(entries[3].isGroup)
    }

    @Test("The heading counts members with the owner and groups separately")
    func headings() throws {
        let ownerOnly = try aclWith(owner: minimalUser("u-owner", username: "owner"), users: [], groups: [])
        #expect(ProjectAccessEntry.heading(ProjectAccessEntry.entries(ownerOnly)) == "1 member")

        let threeMembers = try aclWith(
            owner: minimalUser("u-owner", username: "owner"),
            users: [try aclUser("u-1", username: "bob"), try aclUser("u-2", username: "carol")],
            groups: []
        )
        #expect(ProjectAccessEntry.heading(ProjectAccessEntry.entries(threeMembers)) == "3 members")

        let withGroup = try aclWith(
            owner: minimalUser("u-owner", username: "owner"),
            users: [try aclUser("u-1", username: "bob")],
            groups: [try aclGroup("g-1", name: "designers")]
        )
        #expect(ProjectAccessEntry.heading(ProjectAccessEntry.entries(withGroup)) == "2 members, 1 group")

        let withEveryone = try aclWith(
            owner: minimalUser("u-owner", username: "owner"),
            users: [try aclUser("u-1", username: "bob")],
            groups: [try aclGroup("org-a", name: "Everyone"), try aclGroup("g-1", name: "designers")]
        )
        #expect(ProjectAccessEntry.heading(ProjectAccessEntry.entries(withEveryone)) == "Everyone, 2 members, 1 group")
        #expect(ProjectAccessEntry.members(memberCount: 1, groupCount: 1, sharedWithEveryone: true) == "Everyone, 1 member")
    }
}

// MARK: - ProjectInstructionsModel

@MainActor
@Suite("Project instructions")
struct ProjectInstructionsTests {
    func editor(instructions: String) -> (QueryCache, ProjectPageModel, ProjectInstructionsModel) {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in
            (try? [project("p-1", name: "Alpha")]) ?? []
        }
        cache.setData(.chatProjectInstructions(projectID: "p-1"), as: ChatProjectInstructions.self) { _ in
            ChatProjectInstructions(projectID: "p-1", instructions: instructions)
        }
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: makeService(), currentUserID: "user-me")
        let model = page.makeInstructionsEditor()!
        return (cache, page, model)
    }

    @Test("The draft must differ from the saved text and not be whitespace")
    func canSave() {
        let (_, _, model) = editor(instructions: "Saved text")
        #expect(model.draft == "Saved text")
        #expect(!model.canSave)

        model.draft = "   "
        #expect(!model.canSave)

        model.draft = "New instructions"
        #expect(model.canSave)
    }

    @Test("A newer saved value conflicts until the draft is kept or replaced")
    func conflict() {
        let (cache, _, model) = editor(instructions: "Saved text")
        model.draft = "My draft"

        cache.setData(.chatProjectInstructions(projectID: "p-1"), as: ChatProjectInstructions.self) { _ in
            ChatProjectInstructions(projectID: "p-1", instructions: "Newer text")
        }
        #expect(model.hasConflict)
        #expect(!model.canSave)

        model.keepDraft()
        #expect(!model.hasConflict)
        #expect(model.draft == "My draft")
        #expect(model.canSave)

        model.loadLatest()
        #expect(model.draft == "Newer text")
        #expect(model.baseInstructions == "Newer text")
        #expect(!model.canSave)
    }

    @Test("Leaving asks only while there is unsaved text")
    func asksBeforeLeaving() async {
        let (cache, page, _) = editor(instructions: "Saved text")
        var service = makeService()
        service.updateInstructions = { project, text in ChatProjectInstructions(projectID: project.id, instructions: text) }
        let model = ProjectInstructionsModel(project: page.project!, service: service, cache: cache)
        #expect(!model.asksBeforeLeaving)
        model.draft = "Saved text  "
        #expect(!model.asksBeforeLeaving)
        model.draft = ""
        #expect(model.asksBeforeLeaving)
        model.draft = "New text"
        #expect(model.asksBeforeLeaving)
        model.draft = "Saved text"
        #expect(!model.asksBeforeLeaving)

        model.draft = "New text"
        #expect(await model.save())
        #expect(!model.asksBeforeLeaving)
    }

    @Test("The text of a replaced page shows again until it is saved, deleted or discarded")
    func keptDraft() async throws {
        let cache = QueryCache(sleep: { _ in })
        let projects = try [project("p-1", name: "Alpha"), project("p-2", name: "Beta")]
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
        func store(_ text: String, in id: String) {
            cache.setData(.chatProjectInstructions(projectID: id), as: ChatProjectInstructions.self) { _ in
                ChatProjectInstructions(projectID: id, instructions: text)
            }
        }
        store("Saved text", in: "p-1")
        store("Other text", in: "p-2")
        var service = makeService()
        service.updateInstructions = { project, text in ChatProjectInstructions(projectID: project.id, instructions: text) }
        service.deleteInstructions = { _ in }
        let drafts = FormDrafts()
        func open(_ id: String) -> ProjectInstructionsModel {
            ProjectPageModel(projectID: id, cache: cache, service: service, currentUserID: "user-me", drafts: drafts)
                .makeInstructionsEditor()!
        }

        open("p-1").draft = "Typed"
        #expect(open("p-2").draft == "Other text")
        store("Newer text", in: "p-1")
        #expect(open("p-1").draft == "Typed")
        #expect(open("p-1").hasConflict)

        open("p-1").discard()
        #expect(open("p-1").draft == "Newer text")
        open("p-1").draft = "Typed again"
        #expect(await open("p-1").save())
        #expect(open("p-1").draft == "Typed again")
        #expect(!open("p-1").hasConflict)
        open("p-1").draft = "Not saved"
        #expect(await open("p-1").delete())
        #expect(open("p-1").draft.isEmpty)
    }

    @Test("Edit project opens with the input of a sheet that closed, until it is saved or discarded")
    func keptForm() async throws {
        let cache = QueryCache(sleep: { _ in })
        let projects = try [project("p-1", name: "Alpha"), project("p-2", name: "Beta")]
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
        var service = makeService()
        service.update = { project, _ in project }
        let drafts = FormDrafts()
        func edit(_ id: String) -> ProjectFormModel {
            ProjectPageModel(projectID: id, cache: cache, service: service, currentUserID: "user-me", drafts: drafts).makeEditForm()!
        }

        edit("p-1").name = "Typed"
        #expect(edit("p-1").name == "Typed")
        #expect(edit("p-2").name == "Beta")
        edit("p-1").discard()
        #expect(edit("p-1").name == "Alpha")
        edit("p-1").name = "Typed again"
        #expect(await edit("p-1").submit() != nil)
        #expect(edit("p-1").name == "Alpha")
    }

    @Test("A failed save still asks, a deleted text does not")
    func asksAfterAFailure() async {
        let (cache, page, _) = editor(instructions: "Saved text")
        var service = makeService()
        service.updateInstructions = { _, _ in throw APIError.http(status: 500, response: nil, body: nil) }
        service.deleteInstructions = { _ in }
        let failing = ProjectInstructionsModel(project: page.project!, service: service, cache: cache)
        failing.draft = "New text"
        #expect(await !failing.save())
        #expect(failing.asksBeforeLeaving)
        #expect(await failing.delete())
        #expect(!failing.asksBeforeLeaving)
    }
}

// MARK: - ProjectPageModel

@MainActor
@Suite("Project page")
struct ProjectPageTests {
    @Test("A project missing from the loaded list is not found")
    func notFound() async throws {
        let service = makeService(projects: [try project("p-1", name: "Alpha")])
        let cache = QueryCache(sleep: { _ in })
        let page = ProjectPageModel(projectID: "missing", cache: cache, service: service, currentUserID: "user-me")
        page.start()
        await until { cache.hasData(.chatProjects) }
        #expect(isNotFound(page.content))
    }

    @Test("Pinned chats are the viewer's own, sorted by pin order")
    func pinnedChats() async throws {
        let chats = [
            try chat("c-2", projectID: "p-1", pinOrder: 2),
            try chat("c-other", ownerID: "user-her", projectID: "p-1", pinOrder: 3),
            try chat("c-1", projectID: "p-1", pinOrder: 1),
            try chat("c-unpinned", projectID: "p-1"),
            try chat("c-archived", projectID: "p-1", archived: true, pinOrder: 5),
            try chat("c-elsewhere", projectID: "p-2", pinOrder: 1),
        ]
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in
            (try? [project("p-1", name: "Alpha")]) ?? []
        }
        let page = ProjectPageModel(
            projectID: "p-1", cache: cache,
            service: makeService(chats: chats), currentUserID: "user-me"
        )
        page.start()
        await until { page.chats != nil }
        #expect(page.chats?.count == 4)
        #expect(page.pinnedChats.map(\.id) == ["c-1", "c-2"])
        #expect(page.unpinnedChats.map(\.id) == ["c-other", "c-unpinned"])
    }

    @Test("A 403 access list means sharing is disabled")
    func sharingDisabled() async throws {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in
            (try? [project("p-1", name: "Alpha")]) ?? []
        }
        let service = makeService(aclResult: .failure(APIError.http(status: 403, response: nil, body: nil)))
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: service, currentUserID: "user-me")
        page.start()
        await until { page.aclState.error != nil }
        #expect(page.isSharingDisabled)
        #expect(page.accessEntries == nil)
    }

    @Test("The skills summary counts skills and disabled ones")
    func skillsSummary() async throws {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in
            (try? [project("p-1", name: "Alpha")]) ?? []
        }
        let now = timestamp(referenceNow)
        let scope = SkillsScope(
            list: {
                [
                    SkillMetadata(id: "s-1", name: "review", description: "", enabled: true, displayName: "Review",
                                  action: false, modelInvocable: true, createdAt: now, updatedAt: now),
                    SkillMetadata(id: "s-2", name: "lint", description: "", enabled: false, displayName: "Lint",
                                  action: false, modelInvocable: true, createdAt: now, updatedAt: now),
                ]
            },
            detail: { _ in throw URLError(.unsupportedURL) },
            create: { _ in throw URLError(.unsupportedURL) },
            update: { _, _ in throw URLError(.unsupportedURL) },
            remove: { _ in throw URLError(.unsupportedURL) }
        )
        let page = ProjectPageModel(
            projectID: "p-1", cache: cache,
            service: makeService(skills: scope), currentUserID: "user-me"
        )
        page.start()
        await until { page.skillsSummary != nil }
        #expect(page.skillsSummary == "2 skills, 1 disabled")
    }

    @Test("Project skill edits refresh the composer's list on any outcome (chatProjectSkills.ts:44-116)")
    func skillEditsRefreshTheComposerList() async throws {
        let cache = QueryCache(sleep: { _ in })
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in
            (try? [project("p-1", name: "Alpha")]) ?? []
        }
        let fetches = CallLog()
        let key = QueryKey.chatProjectSkills(projectID: "p-1")
        cache.observe(QueryDefinition(key: key) { fetches.append("list"); return [SkillMetadata]() })
        await until { cache.hasData(key) && !cache.state(key).isFetching }
        let failing = SkillsScope(
            list: { [] },
            detail: { _ in throw URLError(.unsupportedURL) },
            create: { _ in throw URLError(.unsupportedURL) },
            update: { _, _ in throw URLError(.unsupportedURL) },
            remove: { _ in throw URLError(.unsupportedURL) }
        )
        let page = ProjectPageModel(projectID: "p-1", cache: cache, service: makeService(skills: failing), currentUserID: "user-me")
        page.start()
        let scope = try #require(page.skills?.scope)

        _ = try? await scope.create(CreateSkillRequest(content: "body"))
        await until { !cache.state(key).isFetching }
        #expect(fetches.calls.count == 2)
        _ = try? await scope.update("review", UpdateSkillRequest(enabled: false))
        await until { !cache.state(key).isFetching }
        #expect(fetches.calls.count == 3)
        try? await scope.remove("review")
        await until { !cache.state(key).isFetching }
        #expect(fetches.calls.count == 4)
    }
}
