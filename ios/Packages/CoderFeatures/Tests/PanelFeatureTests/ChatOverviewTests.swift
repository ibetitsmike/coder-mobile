import CoderModels
import CoderTestSupport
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

    @Test func oneRepositoryShowsItsNameAndMoreTheirNumber() {
        let coder = repo("/home/coder/coder", origin: "https://github.com/coder/coder.git")
        let local = repo("/home/coder/notes")
        #expect(overview(repositories: [coder]).repositoriesSummary == "coder/coder")
        #expect(overview(repositories: [local]).repositoriesSummary == "notes")
        #expect(overview(repositories: [coder, local]).repositoriesSummary == "2")
    }

    @Test func branchesIncludeRefsWithoutPRsAfterOpenPullRequests() {
        let primary = diffStatus(branch: "main")
        let chat = makeChat(diffStatus: primary, diffStatuses: [
            primary,
            diffStatus(branch: "accepted", prNumber: 42, state: "open", title: "  Fix  ", extra: ["approved": true]),
            diffStatus(branch: "changes", prNumber: 43, state: "open", extra: ["approved": true, "changes_requested": true]),
            diffStatus(branch: "draft", prNumber: 44, state: "open", draft: true, extra: ["approved": true]),
            diffStatus(branch: "next", url: "https://github.com/coder/coder/pull/77", state: "open"),
        ])
        let result = overview(chat: chat).branches
        #expect(result.rows.map(\.label) == ["#77 Pull request", "#42 Fix", "#43 Pull request", "#44 Pull request", "main"])
        #expect(result.rows.map(\.state) == [.review, .approved, .changes, .draft, .noPR])
        #expect(result.summary == "1 approved")
        #expect(result.title == "5 branches")
        #expect(!result.showRepoNames)
    }

    /// `shared/fixtures/contracts/overview-current-work.json`, for both apps.
    @Test func theOrderMatchesTheSharedCases() throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/overview-current-work.json"))
        let cases = try #require(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        for item in try #require(cases["subagents"]) {
            let statuses = try #require(item["statuses"] as? [String])
            let result = overview(chat: makeChat(extra: ["children": statuses.enumerated().map { child("\($0)", $1) }]))
            #expect(result.shownSubagents.compactMap { Int($0.id) } == item["shown"] as? [Int], "\(item["name"] ?? "")")
            let title = "Subagents \u{00B7} \(item["active"] ?? "") of \(statuses.count) active"
            #expect(result.subagentsTitle == title)
        }
        for item in try #require(cases["branches"]) {
            let statuses = try #require(item["statuses"] as? [[String: Any]])
            let primary = try #require(item["primary"] as? Int)
            let result = overview(chat: makeChat(diffStatus: statuses[primary], diffStatuses: statuses)).branches
            let order = try #require(item["order"] as? [Int])
            let names = order.map { statuses[$0]["git_branch"] as? String }
            #expect(result.rows.map(\.status.gitBranch) == names, "\(item["name"] ?? "")")
        }
    }

    @Test func lastKnownRepositoriesHaveNoBranchCountsOrAction() {
        let repos = decodeFixture([WorkspaceAgentRepoChanges].self, [repo("/home/coder/api", branch: "main", diff: "+++ b/x\n+a\n")])
        let result = ChatOverview(
            chat: makeChat(), repositories: ["/home/coder/api": repos[0]],
            repoStats: ["/home/coder/api": DiffStats(additions: 1, deletions: 0)],
            lastKnownRoots: ["/home/coder/site", "/home/coder/api"], statusOverrides: [:], attachments: [], attachmentsFailed: false
        )
        #expect(result.repos.map(\.name) == ["api", "site"])
        #expect(result.repos.allSatisfy { $0.isLastKnown && $0.branch.isEmpty && !$0.hasChanges })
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
        #expect(result.runs.map(\.rows.count) == [1, 1, 1])
        let legacy = diffStatus(origin: nil, branch: nil, extra: ["head_branch": "legacy"])
        let primary = overview(chat: makeChat(diffStatus: legacy, diffStatuses: [legacy])).branches
        #expect(primary.rows.first?.isSelectable == true)
        #expect(primary.rows.first?.label == "legacy")
    }

    @Test func neighbouringBranchesOfOneRepositoryShareACard() {
        let site = "https://github.com/coder/site.git"
        let chat = makeChat(diffStatuses: [
            diffStatus(branch: "a", prNumber: 1, state: "merged"),
            diffStatus(origin: site, branch: "b", prNumber: 2, state: "open", draft: true),
            diffStatus(branch: "c", prNumber: 3, state: "open"),
            diffStatus(branch: "d", prNumber: 4, state: "open"),
        ])
        let branches = overview(chat: chat).branches
        #expect(branches.runs.map { $0.rows.map(\.status.gitBranch) } == [["d", "c"], ["b"], ["a"]])
        #expect(Set(branches.runs.map(\.id)).count == 3)
    }

    @Test func branchSummaryPrecedence() {
        let unknown = diffStatus(branch: "a", prNumber: 1, state: "future")
        let draft = diffStatus(branch: "b", prNumber: 2, state: "open", draft: true)
        let review = diffStatus(branch: "c", prNumber: 3, state: "open")
        #expect(overview(chat: makeChat(diffStatuses: [unknown])).branches.summary == "Status unknown")
        #expect(overview(chat: makeChat(diffStatuses: [unknown, draft])).branches.summary == "1 draft")
        #expect(overview(chat: makeChat(diffStatuses: [unknown, draft, review])).branches.summary == "1 in review")
    }

    // MARK: Subagents

    @Test func subagentsListRequestsForActionFirstAndHistoryLast() {
        let chat = makeChat(extra: ["children": [
            child("a", "running"), child("b", "waiting"), child("c", "error"),
            child("d", "paused"), child("e", "requires_action"),
        ]])
        let result = overview(chat: chat)
        #expect(result.shownSubagents.map(\.id) == ["e", "a", "d", "b", "c"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 3 of 5 active")
    }

    @Test func subagentsCapAtFiveAndTheTitleCountsEveryChild() {
        let children = (0..<7).map { child("c\($0)", "running") } + [child("idle", "waiting")]
        let result = overview(chat: makeChat(extra: ["children": children]))
        #expect(result.shownSubagents.map(\.id) == ["c0", "c1", "c2", "c3", "c4"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 7 of 8 active")
        #expect(result.orderedSubagents.count == 8)
        #expect(result.subagentsSummary == "7 of 8 active")
    }

    @Test func liveStatusOverridesTheChildsStatus() {
        let chat = makeChat(extra: ["children": [child("a", "running"), child("b", "waiting")]])
        let result = overview(chat: chat, overrides: ["a": .waiting, "b": .requiresAction])
        #expect(result.shownSubagents.map(\.id) == ["b", "a"])
        #expect(result.subagentsTitle == "Subagents \u{00B7} 1 of 2 active")
    }

    @Test func waitingForAnswerSubagentRequestsActionFirst() {
        var waiting = child("a", "waiting")
        waiting["fork_activity"] = ["waits_for_answer": true]
        let chat = makeChat(extra: ["children": [waiting, child("b", "running")]])
        #expect(overview(chat: chat).shownSubagents.map(\.id) == ["a", "b"])
        let overridden = overview(chat: chat, overrides: ["a": .waiting])
        #expect(overridden.subagents[0].status == .requiresAction)
        #expect(overridden.shownSubagents.map(\.id) == ["a", "b"])
    }

    @Test func runningSubagentAppliesLiveStatusBeforeShownStatus() {
        var running = child("a", "running")
        running["fork_activity"] = ["waits_for_answer": true]
        let chat = makeChat(extra: ["children": [running]])
        #expect(overview(chat: chat, overrides: ["a": .waiting]).subagents[0].status == .requiresAction)
        #expect(overview(chat: chat, overrides: ["a": .running]).subagents[0].status == .running)
        #expect(overview(chat: chat).subagents[0].status == .running)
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
        #expect(OverviewSection.resolve([]) == [.automations, .repositories, .branches, .subagents, .attachments])
        let order = OverviewSection.resolve(["attachments", "unknown", "pull_requests", "attachments"])
        #expect(order == [.attachments, .branches, .automations, .repositories, .subagents])
    }

    @Test func showsAutomationsAddsTheSection() {
        var result = overview()
        #expect(!result.visibleSections.contains(.automations))
        result.showsAutomations = true
        #expect(result.visibleSections.contains(.automations))
    }

    @Test func sectionMovesKeepHiddenSlotsAndRejectStaleDrags() {
        let order = OverviewSection.allCases
        let shown: [OverviewSection] = [.repositories, .subagents, .attachments]
        let moved = OverviewSection.moving(.attachments, to: .repositories, order: order, shown: shown, atPickup: shown)
        #expect(moved == ["automations", "attachments", "pull_requests", "repositories", "subagents"])
        let down = OverviewSection.moving(.repositories, to: .attachments, order: order, shown: shown, atPickup: shown)
        #expect(down == ["automations", "subagents", "pull_requests", "attachments", "repositories"])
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
