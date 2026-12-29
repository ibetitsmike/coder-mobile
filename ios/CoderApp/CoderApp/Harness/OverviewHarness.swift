#if DEBUG
import CoderModels
import Foundation
import PanelFeature
import QueryCache
import SwiftUI

/// The overview card over the regular conversation, with the sidebar
/// collapsed so a 13-inch iPad in landscape is wide enough for it.
@MainActor
enum OverviewHarness {
    nonisolated static let screenIDs = ["Overview-Card", "Overview-AutomationsFailed", "Overview-Empty", "Overview-Loading", "Overview-Sidebar"]

    struct Fixture {
        let panel: ChatPanelModel
        let conversation: any ChatOverviewConversation
        let showsSidebar: Bool
        let automations: ChatOverviewAutomations?
    }

    static func screen(_ id: String) -> AnyView? {
        let fixture: Fixture
        switch id {
        case "Overview-Card":
            fixture = Fixture(
                panel: panel(.full), conversation: conversation(full: true), showsSidebar: false,
                automations: cardAutomations()
            )
        case "Overview-AutomationsFailed":
            fixture = Fixture(
                panel: panel(.full), conversation: conversation(full: true), showsSidebar: false,
                automations: failedAutomations()
            )
        case "Overview-Empty":
            fixture = Fixture(panel: panel(.empty), conversation: conversation(full: false), showsSidebar: false, automations: nil)
        case "Overview-Loading":
            fixture = Fixture(panel: panel(.loading), conversation: conversation(full: false), showsSidebar: false, automations: nil)
        case "Overview-Sidebar":
            fixture = Fixture(panel: panel(.full), conversation: conversation(full: true), showsSidebar: true, automations: nil)
        default: return nil
        }
        return AnyView(HarnessRegular(variant: .overview, overview: fixture))
    }

    private static func cardAutomations() -> ChatOverviewAutomations {
        ChatOverviewAutomations(
            rows: [
                .init(id: "nightly-triage", name: "Nightly triage", isScheduled: true, isPaused: false, createdChat: true),
                .init(id: "new-issues", name: "New issues", isScheduled: false, isPaused: false, createdChat: false),
                .init(id: "release-notes", name: "Release notes", isScheduled: true, isPaused: true, createdChat: false),
            ],
            failed: false, isLoading: false, retry: {}, open: { _ in }
        )
    }

    private static func failedAutomations() -> ChatOverviewAutomations {
        ChatOverviewAutomations(rows: [], failed: true, isLoading: false, retry: {}, open: { _ in })
    }

    private enum Content { case full, empty, loading }

    private static func panel(_ content: Content) -> ChatPanelModel {
        let now = Date()
        var chat = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: now, extra: [
            "workspace_id": AgentsHarness.workspaceID, "agent_id": PanelHarness.agentID,
        ])
        var repositories: [[String: Any]] = []
        if content == .full {
            let statuses: [[String: Any]] = [
                pullRequest(18411, "fix(provisionerd): wait for the heartbeat flush", state: "open", draft: true, additions: 42, deletions: 7),
                pullRequest(18402, "feat: add workspace quota endpoint", state: "merged", draft: false, additions: 318, deletions: 24),
                [
                    "chat_id": chat.id, "remote_origin": PanelHarness.origin, "git_branch": "chore/bump-terraform",
                    "pull_request_title": "", "pull_request_draft": false, "changes_requested": false,
                    "additions": 12, "deletions": 12, "changed_files": 2,
                ],
            ]
            chat.diffStatuses = statuses.map { AgentsHarness.decode(ChatDiffStatus.self, $0) }
            let children: [(String, String)] = [
                ("Run the provisioner suite 200 times", "running"),
                ("Check the heartbeat flush on Windows", "requires_action"),
                ("Bisect the flaky timeout", "error"),
                ("Review runner_test.go", "waiting"),
                ("Draft the PR description", "paused"),
                ("Profile the ticker loop", "running"),
                ("Update the provisioner docs", "interrupting"),
            ]
            chat.children = children.enumerated().map { index, child in
                AgentsHarness.chat(40 + index, child.0, status: child.1, ago: 60, now: now, extra: ["parent_chat_id": chat.id])
            }
            repositories = [
                ["repo_root": PanelHarness.repoRoot, "branch": PanelHarness.branch, "remote_origin": PanelHarness.origin, "unified_diff": PanelHarness.workingDiff],
                ["repo_root": "/home/coder/site", "branch": "main", "remote_origin": "", "unified_diff": ""],
                ["repo_root": "/home/coder/terraform-provider-coder", "branch": "", "remote_origin": "", "unified_diff": ""],
                ["repo_root": "/home/coder/vscode-coder", "branch": "feat/remote-auth", "remote_origin": "", "unified_diff": "+a\n+b\n-c\n"],
            ]
        }
        let cache = QueryCache()
        cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let frame = changesFrame(repositories)
        let watcher = GitWatcher(service: GitWatchService { _ in
            AsyncStream { continuation in
                continuation.yield(.open)
                continuation.yield(.frame(.text(frame)))
            }
        })
        let preferences = PanelPreferences.inMemory()
        let diff = AgentsHarness.decode(ChatDiffContents.self, ["chat_id": chat.id, "diff": PanelHarness.workingDiff])
        let git = GitPanelModel(chatID: chat.id, cache: cache, watcher: watcher, preferences: preferences) { _, _ in diff }
        let workspace = PanelHarness.workspace(now: now, withMenuItems: false, name: "coder-dev-jordan")
        let watch = ChatWorkspaceWatch(service: ChatWorkspaceService(
            workspace: { _ in workspace },
            watch: { _ in AsyncStream { $0.yield(.open) } }
        ))
        let cost = ChatCost(chatID: chat.id, totalCostMicros: 1_284_500, requestCount: 38, unpricedRequestCount: 2)
        let summary = ChatSummaryModel(
            chatID: chat.id,
            cache: cache,
            fetchEntitlements: {
                Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: content != .empty)], hasLicense: true)
            },
            fetchCost: { _ in
                if content == .loading { try await Task.sleep(for: .seconds(3600)) }
                return cost
            }
        )
        return ChatPanelModel(
            chatID: chat.id, cache: cache, summary: summary, git: git, workspace: watch,
            terminal: PanelHarness.sampleTerminal, deploymentURL: URL(string: "https://coder.example.com")!, preferences: preferences
        )
    }

    private static func pullRequest(_ number: Int, _ title: String, state: String, draft: Bool, additions: Int, deletions: Int) -> [String: Any] {
        [
            "chat_id": "", "remote_origin": PanelHarness.origin, "git_branch": "branch-\(number)",
            "url": "https://github.com/coder/coder/pull/\(number)", "pull_request_state": state,
            "pull_request_title": title, "pull_request_draft": draft, "changes_requested": false,
            "additions": additions, "deletions": deletions, "changed_files": 3, "pr_number": number,
        ]
    }

    private static func changesFrame(_ repositories: [[String: Any]]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["type": "changes", "repositories": repositories])
        return String(decoding: data, as: UTF8.self)
    }

    private static func conversation(full: Bool) -> HarnessOverviewConversation {
        HarnessOverviewConversation(
            attachments: full ? [
                ChatOverviewAttachment(id: "a1", name: "heartbeat-trace.png"),
                ChatOverviewAttachment(id: "a2", name: "runner_test.log"),
            ] : [],
            failed: full
        )
    }
}

@MainActor
private final class HarnessOverviewConversation: ChatOverviewConversation {
    let overviewAttachments: [ChatOverviewAttachment]
    let earlierAttachmentsFailed: Bool

    init(attachments: [ChatOverviewAttachment], failed: Bool) {
        overviewAttachments = attachments
        earlierAttachmentsFailed = failed
    }

    var earlierAttachmentsKey: Int64? { nil }
    var isLoadingEarlierAttachments: Bool { false }
    func loadEarlierAttachments() async {}
    var subagentStatusOverrides: [String: ChatStatus] { [:] }
}
#endif
