import CoderModels
import DesignKit
import SwiftUI

/// Overview in the regular layout's card: what the chat belongs to, then what
/// it holds. A row of the second group opens its page in the card.
struct OverviewCards: View {
    let panel: ChatPanelModel
    let conversation: (any ChatOverviewConversation)?
    let automations: ChatOverviewAutomations?
    let project: ChatOverviewProject?
    let onOpenChat: ((String) -> Void)?
    let onViewWorkspace: ((Workspace) -> Void)?
    let attachmentBrowser: AnyView?
    @Environment(\.agentPreferences) private var preferences
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks

    private enum Fact: String, Identifiable {
        case project, workspace, cost
        var id: Self { self }
    }

    private struct Group: Identifiable {
        let section: OverviewSection
        var id: OverviewSection { section }
    }

    private var rows: OverviewRows {
        OverviewRows(
            panel: panel, conversation: conversation, automations: automations,
            onOpenChat: onOpenChat, showsDeploymentLinks: showsDeploymentLinks
        )
    }

    var body: some View {
        let overview = rows.overview
        let order = OverviewSection.resolve(preferences?.overviewSectionOrder ?? [])
        let shown = order.filter(overview.visibleSections.contains)
        VStack(spacing: 0) {
            if let page = panel.overviewPage, shown.contains(page) {
                VStack(spacing: 0) {
                    PanelPageHeader(title: title(page, overview: overview), onBack: { panel.overviewPage = nil }) {}
                    scroll { self.page(page, overview: overview) }
                        .id(page)
                }
                .panelPage { panel.overviewPage = nil }
            } else {
                scroll {
                    facts
                    if !shown.isEmpty {
                        OutlinedRows(items: shown.map(Group.init)) { group in
                            groupRow(group.section, overview: overview, shown: shown, order: order)
                        }
                    }
                    summary
                }
            }
        }
        .modifier(OverviewLoading(model: panel.summary, conversation: conversation, usesPreferences: true))
        .task(id: panel.chatID) { automations?.retry() }
    }

    private func scroll(@ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CoderMetrics.space12, content: content)
                .padding(.horizontal, CoderMetrics.space16)
                .padding(.top, CoderMetrics.space8)
                .padding(.bottom, CoderMetrics.space24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: What the chat belongs to

    private var workspace: Workspace? {
        panel.workspace.workspace.flatMap { $0.id == panel.workspaceID ? $0 : nil }
    }

    private var isWorkspaceUnavailable: Bool {
        panel.workspaceID.map { $0 == panel.workspace.failedWorkspaceID } ?? false
    }

    @ViewBuilder
    private var facts: some View {
        let hasCost = panel.summary.chat != nil && panel.summary.cost != .hidden
        let facts: [Fact] = (project == nil ? [] : [.project])
            + (workspace == nil && !isWorkspaceUnavailable ? [] : [.workspace]) + (hasCost ? [.cost] : [])
        if !facts.isEmpty {
            OutlinedRows(items: facts) { fact in
                switch fact {
                case .project:
                    OverviewFactRow(systemImage: "folder", label: L10n.string("overview.project"), action: project?.open) {
                        Text(verbatim: project?.name ?? "")
                    }
                case .workspace: workspaceRow
                case .cost:
                    OverviewFactRow(systemImage: "centsign.circle", label: L10n.string("overview.cost")) {
                        ChatCostText(cost: panel.summary.cost)
                    }
                }
            }
            if panel.summary.isSubagent, case .value = panel.summary.cost {
                Text(L10n.string("summary.subagentCostNote"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, CoderMetrics.space4)
            }
        }
    }

    @ViewBuilder
    private var workspaceRow: some View {
        let label = L10n.string("overview.workspace")
        if let workspace {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let status = WorkspacePillStatus.overview(workspace: workspace, agent: panel.agent, now: context.date)
                OverviewFactRow(
                    systemImage: status.kind.isTrouble ? "exclamationmark.triangle" : "display", label: label,
                    status: status.text, color: status.kind.overviewColor,
                    action: onViewWorkspace.map { open in { open(workspace) } }
                ) {
                    Text(verbatim: workspace.name)
                }
            }
        } else {
            OverviewFactRow(systemImage: "display", label: label) {
                Text(L10n.string("summary.cost.unavailable")).foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }

    // MARK: What the chat holds

    private func title(_ section: OverviewSection, overview: ChatOverview) -> String {
        switch section {
        case .branches: overview.branches.title
        case .attachments: rows.attachmentsTitle(overview)
        case .automations, .repositories, .subagents: section.name
        }
    }

    private func count(_ section: OverviewSection, overview: ChatOverview) -> String? {
        switch section {
        case .automations: automations?.failed == true ? L10n.string("summary.cost.unavailable") : automations.map { String($0.rows.count) }
        case .repositories: overview.repositoriesSummary
        case .branches: overview.branches.summary
        case .subagents: overview.subagentsSummary
        case .attachments: nil
        }
    }

    private func groupRow(
        _ section: OverviewSection, overview: ChatOverview, shown: [OverviewSection], order: [OverviewSection]
    ) -> some View {
        let index = shown.firstIndex(of: section) ?? 0
        let canMove = preferences?.overviewSectionOrder != nil && shown.count > 1
        func move(to target: Int) {
            guard let next = OverviewSection.moving(section, to: shown[target], order: order, shown: shown, atPickup: shown) else { return }
            preferences?.saveOverviewSectionOrder(next)
        }
        return Button { panel.overviewPage = section } label: {
            HStack(spacing: CoderMetrics.space12) {
                StackingRow(fills: true) {
                    Text(verbatim: title(section, overview: overview))
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(CoderColor.contentPrimary)
                } trailing: {
                    if let count = count(section, overview: overview) {
                        Text(verbatim: count)
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowChevron()
            }
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .contextMenu {
            if canMove {
                Button(L10n.string("overview.moveUp"), systemImage: "arrow.up") { move(to: index - 1) }
                    .disabled(index == 0)
                Button(L10n.string("overview.moveDown"), systemImage: "arrow.down") { move(to: index + 1) }
                    .disabled(index + 1 == shown.count)
            }
        }
        .accessibilityActions {
            if canMove, index > 0 { Button(L10n.string("overview.moveUp")) { move(to: index - 1) } }
            if canMove, index + 1 < shown.count { Button(L10n.string("overview.moveDown")) { move(to: index + 1) } }
        }
    }

    @ViewBuilder
    private func page(_ section: OverviewSection, overview: ChatOverview) -> some View {
        switch section {
        case .automations:
            if let automations {
                OutlinedRows(items: automations.rows, row: rows.automationRow)
                if automations.failed {
                    retry(L10n.string("overview.automations.failed"), isLoading: automations.isLoading, action: automations.retry)
                }
            }
        case .repositories: OutlinedRows(items: overview.repos, row: rows.repoRow)
        case .branches: branches(overview.branches)
        case .subagents: OutlinedRows(items: overview.orderedSubagents, row: rows.subagentRow)
        case .attachments:
            if let attachmentBrowser {
                attachmentBrowser
            } else if let conversation {
                OutlinedRows(items: overview.attachments) { OverviewRow(icon: .symbol("doc"), label: $0.name) }
                if overview.attachmentsFailed {
                    retry(L10n.string("overview.attachments.loadFailed"), isLoading: conversation.isLoadingEarlierAttachments) {
                        Task { await conversation.loadEarlierAttachments() }
                    }
                }
            }
        }
    }

    private func retry(_ message: String, isLoading: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Text(verbatim: message)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.string("overview.automations.retry"), action: action)
                .outlineActionStyle()
                .disabled(isLoading)
        }
    }

    /// The order is by state, so a repository can come up again.
    @ViewBuilder
    private func branches(_ branches: OverviewBranches) -> some View {
        if branches.showRepoNames {
            ForEach(branches.runs) { run in
                PlaceSectionLabel(branches.label(for: run.rows[0].repo)).padding(.horizontal, 2)
                OutlinedRows(items: run.rows, row: rows.branchRow)
            }
        } else {
            OutlinedRows(items: branches.rows, row: rows.branchRow)
        }
    }

    // MARK: Summary

    @ViewBuilder
    private var summary: some View {
        let model = panel.summary
        if model.chat != nil {
            PlaceSectionLabel(L10n.string("overview.summary"))
                .padding(.horizontal, 2)
                .padding(.top, CoderMetrics.space8)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                ChatSummaryText(model: model, conversation: conversation, links: showsDeploymentLinks)
                date(model.createdAt, label: L10n.string("summary.created"))
                date(model.updatedAt, label: L10n.string("summary.updated"))
            }
            .padding(CoderMetrics.space16)
            .background { CardRowBackground(.only, on: CoderColor.surfaceSecondary) }
        }
    }

    @ViewBuilder
    private func date(_ date: Date?, label: String) -> some View {
        if let date {
            StackingRow(fills: true) {
                Text(label)
            } trailing: {
                Text(date, format: .dateTime.year().month(.abbreviated).day())
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A label with its icon over the value, and a state at the end.
private struct OverviewFactRow<Value: View>: View {
    let systemImage: String
    let label: String
    var status: String?
    var color = CoderColor.contentSecondary
    var action: (() -> Void)?
    @ViewBuilder let value: Value

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityElement(children: .combine)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: CoderMetrics.space12) {
            StackingRow(fills: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text(verbatim: label).foregroundStyle(CoderColor.contentSecondary)
                    } icon: {
                        Image(systemName: systemImage).foregroundStyle(status == nil ? CoderColor.contentSecondary : color)
                    }
                    .labelStyle(FactLabelStyle())
                    .coderTextStyle(.callout)
                    value
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1, atAccessibilitySizes: 3)
                }
            } trailing: {
                if let status {
                    Text(verbatim: status).coderTextStyle(.callout).foregroundStyle(color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if action != nil { RowChevron() }
        }
        .padding(.vertical, 6)
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
    }
}

private struct FactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.imageScale(.small).accessibilityHidden(true)
            configuration.title
        }
    }
}

private extension WorkspacePillStatus.Kind {
    var isTrouble: Bool { self == .warning || self == .error }

    var overviewColor: Color {
        switch self {
        case .success: CoderColor.success
        case .warning: CoderColor.warning
        case .error, .danger: CoderColor.destructive
        case .active: CoderColor.contentLink
        case .inactive: CoderColor.contentSecondary
        }
    }
}
