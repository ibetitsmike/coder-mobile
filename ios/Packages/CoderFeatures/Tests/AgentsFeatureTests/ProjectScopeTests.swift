import AgentsFeature
import CoderModels
import Foundation
import Testing

/// The project scope rules, by row of the edge case table (SPEC section 10).
@Suite("Project scope rules")
struct ProjectScopeTests {
    private func projects(_ count: Int) -> [ChatProject] {
        (0..<count).map { makeProject(id: "p\($0)", name: "Project \($0)") }
    }

    @Test("Capacity follows the measured menu height, lower at accessibility sizes (rows 30, 31)",
          arguments: [
              (844.0, false, false, 8), (678, false, false, 8), (669, false, false, 8), (583, false, false, 8),
              (582, false, false, 7), (667, false, true, 7), (466, false, false, 5), (466, false, true, 4),
              (390, false, false, 3), (390, false, true, 2), (320, false, false, 2),
              (844, true, false, 6), (466, true, false, 3), (390, true, true, 2),
          ])
    func capacity(height: Double, accessibility: Bool, projectSettings: Bool, expected: Int) {
        #expect(ProjectScopeRules.menuCapacity(
            windowHeight: height, isAccessibilitySize: accessibility, showsProjectSettings: projectSettings
        ) == expected)
    }

    @Test("Up to the capacity every project shows, with no All projects row (rows 4, 5)", arguments: [1, 2, 8])
    func allFit(count: Int) {
        let all = projects(count)
        let menu = ProjectScopeRules.menuProjects(all, scopedProjectID: nil, recentIDs: [], capacity: 8)
        #expect(menu.visible == all)
        #expect(!menu.hasMore)
    }

    @Test("One more than the capacity gives All projects the last row (rows 6, 7)", arguments: [9, 14, 200])
    func overflow(count: Int) {
        let menu = ProjectScopeRules.menuProjects(projects(count), scopedProjectID: nil, recentIDs: [], capacity: 8)
        #expect(menu.visible.map(\.id) == (0..<7).map { "p\($0)" })
        #expect(menu.hasMore)
    }

    @Test("The scoped project always shows, then recent ones, in server order (row 8, SPEC 6.2)")
    func scopedAndRecentFirst() {
        let menu = ProjectScopeRules.menuProjects(
            projects(14), scopedProjectID: "p13", recentIDs: ["p12", "gone", "p11", "p12"], capacity: 4
        )
        #expect(menu.visible.map(\.id) == ["p11", "p12", "p13"])
        #expect(menu.hasMore)

        let fill = ProjectScopeRules.menuProjects(projects(14), scopedProjectID: "p9", recentIDs: [], capacity: 4)
        #expect(fill.visible.map(\.id) == ["p0", "p1", "p9"])
    }

    @Test("Pinned projects come first in pin order and keep their rows before the scoped and recent ones")
    func pinnedFirst() {
        let fits = ProjectScopeRules.menuProjects(
            projects(4), pinnedIDs: ["p3", "p1", "gone"], scopedProjectID: nil, recentIDs: [], capacity: 8
        )
        #expect(fits.visible.map(\.id) == ["p3", "p1", "p0", "p2"])
        #expect(!fits.hasMore)

        let overflow = ProjectScopeRules.menuProjects(
            projects(14), pinnedIDs: ["p12", "p10"], scopedProjectID: "p13", recentIDs: ["p11"], capacity: 5
        )
        #expect(overflow.visible.map(\.id) == ["p12", "p10", "p11", "p13"])
        #expect(overflow.hasMore)
    }

    @Test("Summary marks: needs attention wins over working, working over unread, a read project has none")
    func summaryMarks() {
        let summaries = [
            ChatProjectSummary(projectID: "attention", ownUnreadCount: 2, ownRunning: true, ownNeedsAttention: true),
            ChatProjectSummary(projectID: "working", ownUnreadCount: 2, ownRunning: true),
            ChatProjectSummary(projectID: "unread", ownUnreadCount: 1),
            ChatProjectSummary(projectID: "read", ownChatCount: 4),
        ]
        #expect(ProjectScopeRules.activity(summaries) == ["attention": .needsAttention, "working": .working, "unread": .unread])
    }

    @Test("The title's dot also counts another project's unread summary, which no page has loaded")
    func unreadElsewhereFromSummaries() {
        let own = [ChatProjectSummary(projectID: "p1", ownUnreadCount: 3)]
        let other = own + [ChatProjectSummary(projectID: "p2", ownUnreadCount: 1)]
        #expect(!ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: "p1", chats: [], summaries: own))
        #expect(ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: "p1", chats: [], summaries: other))
        #expect(!ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: nil, chats: [], summaries: other))
    }

    @Test("A name another organization uses gets the organization's name (row 10)")
    func labelsAcrossOrganizations() {
        let a = makeProject(id: "a", name: "Platform", organizationID: "o1")
        let b = makeProject(id: "b", name: "platform", organizationID: "o2")
        let c = makeProject(id: "c", name: "Docs", organizationID: "o1")
        let organizations = [
            makeOrganization(id: "o1", name: "acme", displayName: "Acme"),
            makeOrganization(id: "o2", name: "labs", displayName: ""),
        ]
        let labels = ProjectScopeRules.labels([a, b, c], organizations: organizations)
        #expect(labels == ["a": "Platform (Acme)", "b": "platform (labs)", "c": "Docs"])
    }

    @Test("The same name twice in one organization keeps identical labels (row 11)")
    func labelsInOneOrganization() {
        let a = makeProject(id: "a", name: "Platform")
        let b = makeProject(id: "b", name: "Platform")
        #expect(ProjectScopeRules.labels([a, b], organizations: [makeOrganization()]) == ["a": "Platform", "b": "Platform"])
    }

    @Test("Marks come from loaded chats: working wins, archived and unfiled chats count for nothing (row 18)")
    func activityMarks() {
        let chats = [
            makeChat(id: "1", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1", "has_unread": true]),
            makeChat(id: "2", status: "running", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1"]),
            makeChat(id: "3", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p2", "has_unread": true]),
            makeChat(id: "4", status: "running", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p3", "archived": true]),
            makeChat(id: "5", status: "running", updatedAt: "2026-06-15T11:00:00Z"),
        ]
        #expect(ProjectScopeRules.activity(chats) == ["p1": .working, "p2": .unread])
    }

    @Test("The title's dot needs a scope and an unread chat outside it (rows 18, 19)")
    func unreadElsewhere() {
        let inside = makeChat(id: "1", updatedAt: "2026-06-15T11:00:00Z", extra: ["project_id": "p1", "has_unread": true])
        let unfiled = makeChat(id: "2", updatedAt: "2026-06-15T11:00:00Z", extra: ["has_unread": true])
        #expect(!ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: "p1", chats: [inside]))
        #expect(ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: "p1", chats: [inside, unfiled]))
        #expect(!ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: nil, chats: [inside, unfiled]))
    }

    @Test("A stored scope survives a rename and not a removal (rows 14, 15)")
    func reconcile() {
        let renamed = [makeProject(id: "p1", name: "Renamed")]
        #expect(ProjectScopeRules.reconcile(scopedProjectID: "p1", projects: renamed) == "p1")
        #expect(ProjectScopeRules.reconcile(scopedProjectID: "p1", projects: []) == nil)
        #expect(ProjectScopeRules.reconcile(scopedProjectID: nil, projects: renamed) == nil)
    }
}

@Suite("Project scope store")
struct ProjectScopeStoreTests {
    private func defaults() -> UserDefaults {
        let name = "ProjectScopeStoreTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test("Scope and recent projects are kept per deployment and user (rows 27, 28)")
    func perAccount() {
        let defaults = defaults()
        let alice = ProjectScopeStore(defaults: defaults, namespace: "https://a.example.com.alice")
        alice.setScope(.init(projectID: "p1", label: "Platform"))
        alice.recordChosen("p1")
        #expect(ProjectScopeStore(defaults: defaults, namespace: "https://a.example.com.alice").scope?.label == "Platform")

        let otherUser = ProjectScopeStore(defaults: defaults, namespace: "https://a.example.com.bob")
        let otherDeployment = ProjectScopeStore(defaults: defaults, namespace: "https://b.example.com.alice")
        #expect(otherUser.scope == nil && otherUser.recentIDs.isEmpty)
        #expect(otherDeployment.scope == nil && otherDeployment.recentIDs.isEmpty)

        alice.setScope(nil)
        #expect(alice.scope == nil)
    }

    @Test("Recent projects: newest first, no repeats, at most 8, gone ones dropped")
    func recent() {
        let store = ProjectScopeStore(defaults: defaults(), namespace: "d.u")
        for index in 0..<10 { store.recordChosen("p\(index)") }
        store.recordChosen("p5")
        #expect(store.recentIDs == ["p5", "p9", "p8", "p7", "p6", "p4", "p3", "p2"])
        store.keepRecent(["p9", "p2"])
        #expect(store.recentIDs == ["p9", "p2"])
    }
}
