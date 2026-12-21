import CoderModels
import DesignKit
import Foundation

/// One attachment row's data, passed in by the conversation's owner.
public struct ChatOverviewAttachment: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The inspector's data (`ChatOverviewCard.tsx`).
public struct ChatOverview: Equatable, Sendable {
    public struct Repo: Hashable, Sendable, Identifiable {
        public var root: String
        /// The row label. `root` stays the row's key, so names may repeat.
        public var name: String
        /// Empty when HEAD is on no branch, such as a detached HEAD.
        public var branch: String
        public var stats: DiffStats
        public var id: String { root }
    }

    public struct Subagent: Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var status: ChatStatus
    }

    public var repos: [Repo]
    let branches: OverviewBranches
    public var subagents: [Subagent]
    /// Files in the chat's messages, newest first.
    public var attachments: [ChatOverviewAttachment]
    /// Loading the attachments before the loaded messages failed.
    public var attachmentsFailed: Bool

    public init(
        chat: Chat?,
        repositories: [String: WorkspaceAgentRepoChanges],
        repoStats: [String: DiffStats],
        statusOverrides: [String: ChatStatus],
        attachments: [ChatOverviewAttachment],
        attachmentsFailed: Bool
    ) {
        repos = repositories
            .map { root, repo in
                Repo(
                    root: root,
                    name: GitViews.repoLabel(root),
                    branch: repo.branch.trimmingCharacters(in: .whitespacesAndNewlines),
                    stats: repoStats[root] ?? .zero
                )
            }
            .sorted { $0.root.localizedCompare($1.root) == .orderedAscending }
        branches = OverviewBranches(chat: chat)
        subagents = (chat?.children ?? []).map { child in
            Subagent(id: child.id, title: child.title, status: statusOverrides[child.id] ?? child.status)
        }
        self.attachments = attachments
        self.attachmentsFailed = attachmentsFailed
    }

    var visibleSections: Set<OverviewSection> {
        var shown: Set<OverviewSection> = []
        if !repos.isEmpty { shown.insert(.repositories) }
        if !branches.rows.isEmpty { shown.insert(.branches) }
        if !subagents.isEmpty { shown.insert(.subagents) }
        if !attachments.isEmpty || attachmentsFailed { shown.insert(.attachments) }
        return shown
    }

    public var shownSubagents: [Subagent] {
        let urgent = subagents.filter { Self.needsUser($0.status) }
        let active = subagents.filter { !Self.needsUser($0.status) && !Self.isIdle($0.status) }
        let idle = subagents.filter { Self.isIdle($0.status) }
        return Array((urgent + active + idle).prefix(Self.maxSubagentRows))
    }

    /// The heading counts every subagent, so a chat whose subagents are all
    /// idle still shows the count.
    public var subagentsTitle: String {
        let nonIdle = subagents.filter { !Self.isIdle($0.status) }.count
        if nonIdle == 0 {
            return subagents.count == 1 ? L10n.string("overview.subagents.idle")
                : L10n.format("overview.subagents.allIdle", String(subagents.count))
        }
        return L10n.format("overview.subagents.title", String(nonIdle), String(subagents.count))
    }

    /// The sidebar already lists all the children, so Overview has no "Show more" for them.
    static let maxSubagentRows = 5
    static let maxListRows = 3

    static func isIdle(_ status: ChatStatus) -> Bool { status == .waiting }

    static func needsUser(_ status: ChatStatus) -> Bool {
        status == .error || status == .requiresAction
    }
}

extension ChatOverview.Repo {
    /// A repository without changes is plain text: the Git panel has
    /// nothing to show for it.
    public var hasChanges: Bool { stats.additions > 0 || stats.deletions > 0 }
}

/// The first rows and their toggle (`OverviewListSection`, `ChatOverviewCardSection.tsx`).
public struct ChatOverviewList<Item> {
    public var rows: [Item]
    /// Nil when every row fits.
    public var toggleTitle: String?

    public init(items: [Item], isExpanded: Bool) {
        let hidden = items.count - ChatOverview.maxListRows
        rows = isExpanded ? items : Array(items.prefix(ChatOverview.maxListRows))
        if hidden > 0 {
            toggleTitle = isExpanded ? L10n.string("overview.showFewer") : L10n.format("overview.showMore", String(hidden))
        }
    }
}
