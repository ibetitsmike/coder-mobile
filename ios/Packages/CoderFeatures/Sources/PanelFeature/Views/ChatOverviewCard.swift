import CoderModels
import DesignKit
import SwiftUI
import UniformTypeIdentifiers

/// What the inspector reads from the conversation, which the panel feature does
/// not import: the shell bridges it (`useChatAttachments`,
/// `selectSubagentStatusOverrides`).
@MainActor
public protocol ChatOverviewConversation: AnyObject {
    var overviewRepository: URL? { get }
    /// The chat's attachments, newest first.
    var hasCompleteAttachments: Bool { get }
    var overviewAttachments: [ChatOverviewAttachment] { get }
    /// Changes when older messages load, so the earlier list loads again.
    var earlierAttachmentsKey: Int64? { get }
    var isLoadingEarlierAttachments: Bool { get }
    var earlierAttachmentsFailed: Bool { get }
    func loadEarlierAttachments() async
    var subagentStatusOverrides: [String: ChatStatus] { get }
}

extension ChatOverviewConversation {
    public var hasCompleteAttachments: Bool { false }
    public var overviewRepository: URL? { nil }
}

/// The rows of the phone's list and of the pages in the regular layout's card.
@MainActor
struct OverviewRows {
    let panel: ChatPanelModel
    let conversation: (any ChatOverviewConversation)?
    let automations: ChatOverviewAutomations?
    let onOpenChat: ((String) -> Void)?
    let showsDeploymentLinks: Bool

    var overview: ChatOverview {
        ChatOverview(
            chat: panel.chat,
            repositories: panel.git.watcher.repositories,
            repoStats: panel.git.repoStats,
            lastKnownRoots: panel.git.watcher.lastKnownRoots,
            statusOverrides: conversation?.subagentStatusOverrides ?? [:],
            attachments: conversation?.overviewAttachments ?? [],
            attachmentsFailed: conversation?.earlierAttachmentsFailed == true,
            showsAutomations: automations.map { !$0.rows.isEmpty || $0.failed } ?? false
        )
    }

    func attachmentsTitle(_ overview: ChatOverview) -> String {
        guard conversation?.hasCompleteAttachments == true else { return OverviewSection.attachments.name }
        let count = overview.attachments.count
        return count == 1 ? L10n.string("overview.attachment.one") : L10n.format("overview.attachment.many", count.formatted(.number.locale(Locale(identifier: "en_US"))))
    }

    func automationRow(_ row: ChatOverviewAutomations.Row) -> OverviewRow {
        OverviewRow(
            icon: .symbol(row.isScheduled ? "clock" : "bolt"),
            label: row.name,
            subtitle: row.createdChat ? L10n.string("overview.automations.created") : nil,
            detail: row.isPaused ? AnyView(
                Text(L10n.string("overview.automations.paused"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.warning)
            ) : nil,
            action: automations.map { automations in { automations.open(row.id) } }
        )
    }

    func subagentRow(_ subagent: ChatOverview.Subagent) -> OverviewRow {
        OverviewRow(
            icon: .status(subagent.status),
            label: subagent.title.isEmpty ? L10n.string("overview.untitledSubagent") : subagent.title,
            detail: subagent.status == .requiresAction ? AnyView(NeedsYouBadge()) : nil,
            action: onOpenChat.map { open in { open(subagent.id) } }
        )
    }

    func showGit(_ view: GitView) {
        if let item = panel.git.items.first(where: { $0.view == view }) { panel.git.select(item) }
        panel.git.openFile = nil
        panel.tab = .git
    }

    func repoRow(_ repo: ChatOverview.Repo) -> OverviewRow {
        OverviewRow(
            icon: .symbol("folder"),
            label: repo.name,
            subtitle: repo.isLastKnown ? L10n.string("overview.repo.lastKnown")
                : repo.branch.isEmpty ? L10n.string("overview.noBranch") : repo.branch,
            detail: repo.isLastKnown ? nil : AnyView(repoDiffStat(repo.stats)),
            action: repo.hasChanges ? { showGit(.local(repoRoot: repo.root)) } : nil
        )
    }

    func branchRow(_ row: OverviewBranches.Row) -> some View {
        let status = row.status
        let url = row.isSelectable && row.isPullRequest && showsDeploymentLinks ? GitViews.pullRequestURL(status) : nil
        return OverviewRow(
            icon: PullRequestIndicator(diffStatus: status).map(OverviewRow.Icon.pullRequest) ?? .symbol("arrow.triangle.branch"),
            label: row.label,
            subtitle: row.state.label,
            detail: row.isPullRequest ? AnyView(DiffStatBadge(additions: status.additions, deletions: status.deletions)) : nil,
            action: row.isSelectable ? { showGit(.remote(refID: row.id)) } : nil
        )
        .contextMenu {
            if let url { PullRequestActions(url: url) }
        }
    }

    /// A clean repository shows +0 −0, where the shared badge shows nothing.
    @ViewBuilder
    private func repoDiffStat(_ stats: DiffStats) -> some View {
        if stats.additions > 0 || stats.deletions > 0 {
            DiffStatBadge(additions: stats.additions, deletions: stats.deletions)
        } else {
            Text(verbatim: "+0 \u{2212}0")
                .coderTextStyle(.code)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// The sections in the list of the phone's sheet.
struct InspectorOverview: View {
    let panel: ChatPanelModel
    let conversation: (any ChatOverviewConversation)?
    let automations: ChatOverviewAutomations?
    let onOpenChat: ((String) -> Void)?
    let onViewWorkspace: ((Workspace) -> Void)?
    let attachmentBrowser: AnyView?
    @Environment(\.agentPreferences) private var preferences
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @State private var expandedLists: Set<OverviewSection> = []
    @State private var collapsed: Set<OverviewSection> = [.branches]
    @State private var dragID = UUID()

    private var content: OverviewRows {
        OverviewRows(
            panel: panel, conversation: conversation, automations: automations,
            onOpenChat: onOpenChat, showsDeploymentLinks: showsDeploymentLinks
        )
    }

    private var storage: OverviewCollapseStore? {
        guard let preferences, !preferences.isDemo else { return nil }
        return OverviewCollapseStore(preferences: panel.preferences)
    }

    var body: some View {
        let overview = content.overview
        let stored = preferences?.overviewSectionOrder
        let order = OverviewSection.resolve(stored ?? [])
        let visible = overview.visibleSections
        let shown = order.filter(visible.contains)
        if let workspace = panel.workspace.workspace, workspace.id == panel.workspaceID {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let status = WorkspacePillStatus.overview(workspace: workspace, agent: panel.agent, now: context.date)
                let warning = status.kind == .warning || status.kind == .error
                OverviewRow(
                    icon: .symbol(warning ? "exclamationmark.triangle" : "display"),
                    label: workspace.name, subtitle: status.text,
                    action: onViewWorkspace.map { open in { open(workspace) } }
                )
            }
            .surfaceListRow()
        } else if let id = panel.workspaceID, panel.workspace.failedWorkspaceID == id {
            OverviewRow(
                icon: .symbol("display"), label: L10n.string("overview.workspace"),
                subtitle: L10n.string("summary.cost.unavailable")
            )
            .surfaceListRow()
        }
        ForEach(shown, id: \.self) { section in
            Section {
                if !collapsed.contains(section) { sectionRows(section, overview: overview) }
            } header: {
                OverviewHeader(
                    section: section, title: title(section, overview: overview),
                    collapsed: collapsed.contains(section), shown: shown, dragID: dragID,
                    canMove: stored != nil && shown.count > 1,
                    toggle: {
                        if !collapsed.insert(section).inserted { collapsed.remove(section) }
                        panel.overviewPage = nil
                        storage?.set(section, collapsed: collapsed.contains(section), chatID: panel.chatID)
                    },
                    move: { from, to, atPickup in
                        guard let next = OverviewSection.moving(from, to: to, order: order, shown: shown, atPickup: atPickup) else { return false }
                        preferences?.saveOverviewSectionOrder(next)
                        return true
                    }
                )
                // A section's own identity is not one that the list scrolls to.
                .id(section)
            }
        }
        .onChange(of: panel.chatID, initial: true) {
            collapsed = storage?.collapsed(for: panel.chatID) ?? [.branches]
            if let page = panel.overviewPage { collapsed.remove(page) }
        }
        .task(id: panel.chatID) {
            automations?.retry()
        }
    }

    private func title(_ section: OverviewSection, overview: ChatOverview) -> String {
        switch section {
        case .automations: return section.name
        case .branches: return "\(overview.branches.title) · \(overview.branches.summary)"
        case .subagents: return overview.subagentsTitle
        case .attachments:
            return content.attachmentsTitle(overview)
        case .repositories: return section.name
        }
    }

    @ViewBuilder
    private func sectionRows(_ section: OverviewSection, overview: ChatOverview) -> some View {
        switch section {
        case .automations:
            if let automations {
                rows(.automations, items: automations.rows, render: content.automationRow)
                if automations.failed {
                    Text(L10n.string("overview.automations.failed")).surfaceListRow()
                    Button(L10n.string("overview.automations.retry")) {
                        automations.retry()
                    }
                    .disabled(automations.isLoading)
                    .surfaceListRow()
                }
            }
        case .repositories:
            rows(.repositories, items: overview.repos, render: content.repoRow)
        case .branches:
            branchRows(overview.branches)
        case .subagents:
            ForEach(overview.shownSubagents) { subagent in
                content.subagentRow(subagent).surfaceListRow()
            }
        case .attachments:
            if let attachmentBrowser {
                attachmentBrowser
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            } else if let conversation {
                rows(.attachments, items: overview.attachments) { item in
                    OverviewRow(icon: .symbol("doc"), label: item.name)
                }
                if overview.attachmentsFailed {
                    Text(L10n.string("overview.attachments.loadFailed")).surfaceListRow()
                    Button(L10n.string("overview.attachments.retry")) {
                        Task { await conversation.loadEarlierAttachments() }
                    }
                    .disabled(conversation.isLoadingEarlierAttachments)
                    .surfaceListRow()
                }
            }
        }
    }

    @ViewBuilder
    private func rows<Item: Identifiable, Row: View>(
        _ section: OverviewSection, items: [Item], @ViewBuilder render: @escaping (Item) -> Row
    ) -> some View {
        let list = ChatOverviewList(items: items, isExpanded: expandedLists.contains(section))
        ForEach(list.rows) { render($0).surfaceListRow() }
        listToggle(section, title: list.toggleTitle)
    }

    @ViewBuilder
    private func listToggle(_ section: OverviewSection, title: String?) -> some View {
        if let title {
            Button(title) {
                if !expandedLists.insert(section).inserted { expandedLists.remove(section) }
            }
            .accessibilityHint(section.name)
            .surfaceListRow()
            .hoverEffect(.highlight)
        }
    }

    @ViewBuilder
    private func branchRows(_ branches: OverviewBranches) -> some View {
        let list = ChatOverviewList(items: branches.rows, isExpanded: expandedLists.contains(.branches))
        ForEach(Array(list.rows.enumerated()), id: \.element.id) { index, row in
            // The order is by state, so a repository can come up again.
            if branches.showRepoNames, index == 0 || list.rows[index - 1].repo != row.repo {
                Label(branches.label(for: row.repo), systemImage: "folder")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .surfaceListRow()
            }
            content.branchRow(row).surfaceListRow()
        }
        listToggle(.branches, title: list.toggleTitle)
    }
}

extension OverviewSection {
    var name: String {
        switch self {
        case .automations: L10n.string("overview.automations")
        case .repositories: L10n.string("overview.repositories")
        case .branches: L10n.string("overview.branches")
        case .subagents: L10n.string("overview.subagents")
        case .attachments: L10n.string("overview.attachments")
        }
    }
}

private struct OverviewDrag: Codable, Transferable {
    let card: UUID
    let section: OverviewSection
    let shown: [OverviewSection]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json).visibility(.ownProcess)
    }
}

private struct OverviewHeader: View {
    let section: OverviewSection
    let title: String
    let collapsed: Bool
    let shown: [OverviewSection]
    let dragID: UUID
    let canMove: Bool
    let toggle: () -> Void
    let move: (OverviewSection, OverviewSection, [OverviewSection]) -> Bool
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: collapsed ? "chevron.forward" : "chevron.down")
                        .accessibilityHidden(true)
                    Text(verbatim: title)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(L10n.string(collapsed ? "overview.collapsed" : "overview.expanded"))
            .hoverEffect(.highlight)
            if canMove, let index = shown.firstIndex(of: section) {
                Menu {
                    Button(L10n.string("overview.moveUp"), systemImage: "arrow.up") { step(index - 1) }
                        .disabled(index == 0)
                    Button(L10n.string("overview.moveDown"), systemImage: "arrow.down") { step(index + 1) }
                        .disabled(index + 1 == shown.count)
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.format("overview.reorder", section.name))
                .hoverEffect(.highlight)
                .draggable(OverviewDrag(card: dragID, section: section, shown: shown))
            }
        }
        .textCase(nil)
        .foregroundStyle(CoderColor.contentSecondary)
        .background(targeted ? CoderColor.surfaceQuaternary : .clear, in: RoundedRectangle(cornerRadius: 8))
        .dropDestination(for: OverviewDrag.self) { items, _ in
            guard canMove, let item = items.first, item.card == dragID else { return false }
            return move(item.section, section, item.shown)
        } isTargeted: { targeted = $0 }
    }

    private func step(_ index: Int) {
        guard shown.indices.contains(index) else { return }
        _ = move(section, shown[index], shown)
    }
}

/// `OverviewRow`: a button with an action, plain text without one. A
/// button's label and subtitle truncate and its accessibility label keeps
/// them whole; plain text wraps instead.
struct OverviewRow: View {
    enum Icon {
        case symbol(String)
        case status(ChatStatus)
        case pullRequest(PullRequestIndicator)
    }

    let icon: Icon
    let label: String
    var subtitle: String?
    var detail: AnyView?
    var action: (() -> Void)?
    @Environment(\.shellLayout) private var layout

    var body: some View {
        if let action {
            Button(action: action) { content(lineLimit: 2) }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityElement(children: .combine)
        } else {
            content(lineLimit: nil)
                .accessibilityElement(children: .combine)
        }
    }

    private func content(lineLimit: Int?) -> some View {
        HStack(spacing: CoderMetrics.space8) {
            iconView.frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: label)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(lineLimit)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .coderTextStyle(.caption, size: 12)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(lineLimit)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                detail
                    .coderTextStyle(.callout)
                    .monospacedDigit()
                    .fixedSize()
            }
            if action != nil, layout == .regular { RowChevron() }
        }
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
                .imageScale(.small)
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        case .status(let status):
            ChatStatusGlyph(status, size: 16)
        case .pullRequest(let indicator):
            PullRequestGlyph(indicator)
        }
    }
}

/// `DiffStatBadge` (`DiffViewer/DiffStats.tsx:23-48`): nothing for a
/// change of zero lines.
struct DiffStatBadge: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        if additions > 0 || deletions > 0 {
            HStack(spacing: 0) {
                if additions > 0 {
                    Text(verbatim: "+\(additions)")
                        .padding(.horizontal, 6)
                        .background(CoderColor.surfaceGitAdded)
                        .foregroundStyle(CoderColor.gitAddedBright)
                }
                if deletions > 0 {
                    Text(verbatim: "\u{2212}\(deletions)")
                        .padding(.horizontal, 6)
                        .background(CoderColor.surfaceGitDeleted)
                        .foregroundStyle(CoderColor.gitDeletedBright)
                }
            }
            .coderTextStyle(.code)
            .fontWeight(.medium)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(CoderColor.border))
        }
    }
}
