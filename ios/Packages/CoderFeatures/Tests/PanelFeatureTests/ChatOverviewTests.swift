import CoderModels
import Foundation
@testable import PanelFeature
import Testing

private func overview(
    chat: Chat? = makeChat(),
    repositories: [[String: Any]] = [],
    overrides: [String: ChatStatus] = [:]
) -> ChatOverview {
    let repos = decodeFixture([WorkspaceAgentRepoChanges].self, repositories)
    return ChatOverview(
        chat: chat,
        repositories: Dictionary(uniqueKeysWithValues: repos.map { ($0.repoRoot, $0) }),
        repoStats: Dictionary(uniqueKeysWithValues: repos.map { ($0.repoRoot, GitViews.countChanges($0.unifiedDiff)) }),
        statusOverrides: overrides,
        attachments: [],
        attachmentsFailed: false
    )
}

private func child(_ id: String, _ status: String, title: String = "Child") -> [String: Any] {
    var object = makeChildObject()
    object["id"] = id
    object["status"] = status
    object["title"] = title
    return object
}

private func makeChildObject() -> [String: Any] {
    [
        "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0", "owner_id": "me", "last_model_config_id": "",
        "title_source": "generated", "title_updated_at": "2026-11-20T10:00:00Z",
        "created_at": "2026-11-20T10:00:00Z", "updated_at": "2026-11-20T10:00:00Z",
        "archived": false, "shared": false, "pin_order": 0, "mcp_server_ids": [], "labels": [:],
        "has_unread": false, "client_type": "ui", "children": [], "parent_chat_id": "chat-1",
    ]
}

@MainActor
struct ChatOverviewTests {
    // MARK: Repositories and branches

    @Test func reposSortByRootWithTrimmedBranchAndCounts() {
        let result = overview(repositories: [
            repo("/home/coder/site", branch: "  main\n", diff: ""),
            repo("/home/coder/api", branch: "", diff: "+++ b/x\n+a\n+b\n--- a/x\n-c\n"),
        ])
        #expect(result.repos.map(\.root) == ["/home/coder/api", "/home/coder/site"])
        #expect(result.repos.map(\.name) == ["api", "site"])
        #expect(result.repos.map(\.branch) == ["", "main"])
        #expect(result.repos[0].stats == DiffStats(additions: 2, deletions: 1))
        #expect(result.repos[0].hasChanges)
        #expect(!result.repos[1].hasChanges)
    }

    @Test func branchesIncludeRefsWithoutPRsAndPrioritizeApprovalsChangesAndPrimary() {
        let primary = diffStatus(branch: "main")
        let chat = makeChat(diffStatus: primary, diffStatuses: [
            primary,
            diffStatus(branch: "accepted", prNumber: 42, state: "open", title: "  Fix  ", extra: ["approved": true]),
            diffStatus(branch: "changes", prNumber: 43, state: "open", extra: ["approved": true, "changes_requested": true]),
            diffStatus(branch: "draft", prNumber: 44, state: "open", draft: true, extra: ["approved": true]),
            diffStatus(branch: "next", url: "https://github.com/coder/coder/pull/77", state: "open"),
        ])
        let result = overview(chat: chat).branches
        #expect(result.rows.map(\.label) == ["#42 Fix", "#43 Pull request", "main", "#77 Pull request", "#44 Pull request"])
        #expect(result.rows.map(\.state) == [.approved, .changes, .noPR, .review, .draft])
        #expect(result.summary == "1 approved")
        #expect(result.title == "5 branches")
        #expect(!result.showRepoNames)
    }

    @Test func branchGroupsQualifyAmbiguousPathsAndHandleDetachedRefs() {
        let chat = makeChat(diffStatuses: [
            diffStatus(origin: "git@other.example.com:coder/coder.git", branch: "one", prNumber: 1, state: "closed"),
            diffStatus(origin: nil, branch: "two", url: "https://github.com/coder/coder/pull/2", state: "merged"),
            diffStatus(origin: nil, branch: nil),
        ])
        let result = overview(chat: chat).branches
        #expect(result.title == "3 branches in 2 repos")
        #expect(result.summary == "No open PRs")
        #expect(result.showRepoNames)
        #expect(result.rows.map { result.label(for: $0.repo) } == [
            "Unknown repository", "github.com/coder/coder", "other.example.com/coder/coder",
        ])
        #expect(result.rows.map(\.state) == [.detached, .merged, .closed])
        #expect(result.rows.map(\.isSelectable) == [false, true, true])
        let legacy = diffStatus(origin: nil, branch: nil, extra: ["head_branch": "legacy"])
        let primary = overview(chat: makeChat(diffStatus: legacy, diffStatuses: [legacy])).branches
        #expect(primary.rows.first?.isSelectable == true)
        #expect(primary.rows.first?.label == "legacy")
    }

    @Test func branchSummaryPrecedence() {
        let unknown = diffStatus(branch: "a", prNumber: 1, state: "future")
        let draft = diffStatus(branch: "b", prNumber: 2, draft: true)
        let review = diffStatus(branch: "c", prNumber: 3, state: "open")
        #expect(overview(chat: makeChat(diffStatuses: [unknown])).branches.summary == "Status unknown")
        #expect(overview(chat: makeChat(diffStatuses: [unknown, draft])).branches.summary == "1 draft")
        #expect(overview(chat: makeChat(diffStatuses: [unknown, draft, review])).branches.summary == "1 in review")
    }

    // MARK: Subagents

    @Test func subagentsListThoseNeedingTheUserFirstAndIdleChildrenLast() {
        let chat = makeChat(extra: ["children": [
            child("a", "running"), child("b", "waiting"), child("c", "error"),
            child("d", "paused"), child("e", "requires_action"),
        ]])
        let result = overview(chat: chat)
        #expect(result.shownSubagents.map(\.id) == ["c", "e", "a", "d", "b"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 4 of 5 active")
    }

    @Test func subagentsCapAtFiveAndTheTitleCountsEveryChild() {
        let children = (0..<7).map { child("c\($0)", "running") } + [child("idle", "waiting")]
        let result = overview(chat: makeChat(extra: ["children": children]))
        #expect(result.shownSubagents.map(\.id) == ["c0", "c1", "c2", "c3", "c4"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 7 of 8 active")
    }

    @Test func liveStatusOverridesTheChildsStatus() {
        let chat = makeChat(extra: ["children": [child("a", "running"), child("b", "waiting")]])
        let result = overview(chat: chat, overrides: ["a": .waiting, "b": .requiresAction])
        #expect(result.shownSubagents.map(\.id) == ["b", "a"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 1 of 2 active")
    }

    @Test func allIdleSubagentsStillShowTheCount() {
        let result = overview(chat: makeChat(extra: ["children": [child("a", "waiting")]]))
        #expect(result.shownSubagents.map(\.id) == ["a"])
        #expect(result.subagentsTitle == "Subagents · Idle")
        let many = overview(chat: makeChat(extra: ["children": [child("a", "waiting"), child("b", "waiting")]]))
        #expect(many.subagentsTitle == "Subagents · All 2 idle")
    }

    @Test func listsShowThreeRowsAndAToggleCountingHiddenRows() {
        let items = Array(1...5)
        let collapsed = ChatOverviewList(items: items, isExpanded: false)
        #expect(collapsed.rows == [1, 2, 3])
        #expect(collapsed.toggleTitle == "Show 2 more")
        let expanded = ChatOverviewList(items: items, isExpanded: true)
        #expect(expanded.rows == items)
        #expect(expanded.toggleTitle == "Show fewer")
        #expect(ChatOverviewList(items: [1, 2, 3], isExpanded: false).toggleTitle == nil)
    }

    @Test func sectionsOmitEmptyGroupsButKeepAttachmentFailures() {
        var result = overview(chat: makeChat(diffStatuses: [diffStatus()]))
        #expect(result.visibleSections == [.branches])
        result.attachmentsFailed = true
        #expect(result.visibleSections == [.branches, .attachments])
        result.attachmentsFailed = false
        result.attachments = [ChatOverviewAttachment(id: "file1", name: "test")]
        #expect(result.visibleSections == [.branches, .attachments])
    }

    @Test func sectionOrderIgnoresUnknownAndDuplicateIDsAndFillsInMissingOnes() {
        #expect(OverviewSection.resolve([]) == [.repositories, .branches, .subagents, .attachments])
        let order = OverviewSection.resolve(["attachments", "unknown", "pull_requests", "attachments"])
        #expect(order == [.attachments, .branches, .repositories, .subagents])
    }

    @Test func sectionMovesKeepHiddenSlotsAndRejectStaleDrags() {
        let order = OverviewSection.allCases
        let shown: [OverviewSection] = [.repositories, .subagents, .attachments]
        let moved = OverviewSection.moving(.attachments, to: .repositories, order: order, shown: shown, atPickup: shown)
        #expect(moved == ["attachments", "pull_requests", "repositories", "subagents"])
        let down = OverviewSection.moving(.repositories, to: .attachments, order: order, shown: shown, atPickup: shown)
        #expect(down == ["subagents", "pull_requests", "attachments", "repositories"])
        #expect(OverviewSection.moving(.attachments, to: .repositories, order: order, shown: shown, atPickup: order) == nil)
        #expect(OverviewSection.moving(.subagents, to: .subagents, order: order, shown: shown, atPickup: shown) == nil)
    }

    @Test func collapseDefaultsAndIndependentWritesAcrossChatsWindowsAndAccounts() {
        let preferences = PanelPreferences.inMemory()
        let first = OverviewCollapseStore(preferences: preferences.scoped(to: "first"))
        let second = OverviewCollapseStore(preferences: preferences.scoped(to: "first"))
        let other = OverviewCollapseStore(preferences: preferences.scoped(to: "other"))
        #expect(first.collapsed(for: "a") == [.branches])
        first.set(.repositories, collapsed: true, chatID: "a")
        #expect(second.collapsed(for: "a") == [.branches, .repositories])
        second.set(.branches, collapsed: false, chatID: "a")
        #expect(first.collapsed(for: "a") == [.repositories])
        #expect(first.collapsed(for: "b") == [.branches])
        #expect(other.collapsed(for: "a") == [.branches])
        first.set(.repositories, collapsed: false, chatID: "a")
        #expect(second.collapsed(for: "a").isEmpty)
        first.set(.branches, collapsed: true, chatID: "a")
        #expect(second.collapsed(for: "a") == [.branches])
    }

    @Test func collapseKeepsHundredMostRecentlyChangedChats() {
        let store = OverviewCollapseStore(preferences: .inMemory())
        for id in 0..<100 { store.set(.subagents, collapsed: true, chatID: String(id)) }
        store.set(.branches, collapsed: false, chatID: "0")
        store.set(.attachments, collapsed: true, chatID: "100")
        #expect(store.collapsed(for: "0") == [.subagents])
        #expect(store.collapsed(for: "1") == [.branches])
        #expect(store.collapsed(for: "2") == [.branches, .subagents])
        #expect(store.collapsed(for: "100") == [.branches, .attachments])
    }
}
