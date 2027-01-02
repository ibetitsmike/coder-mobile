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
        /// Known from before the agent or its Git socket went away, so its
        /// branch and counts may be old.
        public var isLastKnown = false
        /// `owner/repo` of the origin.
        var fullName: String?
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
    public var showsAutomations: Bool

    public init(
        chat: Chat?,
        repositories: [String: WorkspaceAgentRepoChanges],
        repoStats: [String: DiffStats],
        lastKnownRoots: [String]? = nil,
        statusOverrides: [String: ChatStatus],
        attachments: [ChatOverviewAttachment],
        attachmentsFailed: Bool,
        showsAutomations: Bool = false
    ) {
        repos = (lastKnownRoots ?? Array(repositories.keys))
            .map { root in
                let repo = lastKnownRoots == nil ? repositories[root] : nil
                return Repo(
                    root: root,
                    name: GitViews.repoLabel(root),
                    branch: repo?.branch.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    stats: repo == nil ? .zero : repoStats[root] ?? .zero,
                    isLastKnown: repo == nil,
                    fullName: repo?.remoteOrigin.flatMap { $0.isEmpty ? nil : originRepoLabel($0) }
                )
            }
            .sorted { $0.root.localizedCompare($1.root) == .orderedAscending }
        branches = OverviewBranches(chat: chat)
        subagents = (chat?.children ?? []).map { child in
            var child = child
            child.status = statusOverrides[child.id] ?? child.status
            return Subagent(id: child.id, title: child.title, status: child.shownStatus)
        }
        self.attachments = attachments
        self.attachmentsFailed = attachmentsFailed
        self.showsAutomations = showsAutomations
    }

    var visibleSections: Set<OverviewSection> {
        var shown: Set<OverviewSection> = []
        if !repos.isEmpty { shown.insert(.repositories) }
        if !branches.rows.isEmpty { shown.insert(.branches) }
        if !subagents.isEmpty { shown.insert(.subagents) }
        if !attachments.isEmpty || attachmentsFailed { shown.insert(.attachments) }
        if showsAutomations { shown.insert(.automations) }
        return shown
    }

    public var shownSubagents: [Subagent] { Array(orderedSubagents.prefix(Self.maxSubagentRows)) }

    var orderedSubagents: [Subagent] {
        let urgent = subagents.filter { $0.status == .requiresAction }
        let active = subagents.filter { $0.status != .requiresAction && Self.isActive($0.status) }
        // Children come newest first, so old errors go with the idle ones.
        let history = subagents.filter { !Self.isActive($0.status) }
        return urgent + active + history
    }

    /// The name of the only repository, else how many there are.
    var repositoriesSummary: String {
        repos.count == 1 ? repos[0].fullName ?? repos[0].name : String(repos.count)
    }

    var subagentsSummary: String {
        L10n.format("overview.subagents.summary", String(subagents.count { Self.isActive($0.status) }), String(subagents.count))
    }

    /// The heading counts every subagent, so a chat whose subagents are all
    /// idle still shows the count. An error is neither active nor idle.
    public var subagentsTitle: String {
        let active = subagents.count { Self.isActive($0.status) }
        if active == 0, !subagents.contains(where: { $0.status == .error }) {
            return subagents.count == 1 ? L10n.string("overview.subagents.idle")
                : L10n.format("overview.subagents.allIdle", String(subagents.count))
        }
        return L10n.format("overview.subagents.title", String(active), String(subagents.count))
    }

    /// The sidebar already lists all the children, so Overview has no "Show more" for them.
    static let maxSubagentRows = 5
    static let maxListRows = 3

    static func isActive(_ status: ChatStatus) -> Bool { status != .waiting && status != .error }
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
