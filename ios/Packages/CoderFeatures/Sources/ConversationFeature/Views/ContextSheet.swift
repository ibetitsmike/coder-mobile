import CoderModels
import DesignKit
import SwiftUI

/// The context usage details, from the composer's ring: a sheet, a form
/// sheet on a regular-width iPad. The title is a menu of the pages, Context
/// then each pinned resource kind with its count.
struct ContextSheet: View {
    @Bindable var model: ComposerModel
    /// False in the read-only composer, which manages no servers.
    let allowsManagingServers: Bool
    @State private var page: ContextSheetPage
    @State private var path: [ContextSheetRoute] = []
    @AccessibilityFocusState private var isTitleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mcpConnectionsPage) private var mcpConnectionsPage
    @Environment(\.compactionSettingsPage) private var compactionSettingsPage
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: ComposerModel, allowsManagingServers: Bool, page: ContextSheetPage = .context) {
        self.model = model
        self.allowsManagingServers = allowsManagingServers
        _page = State(initialValue: page)
    }

    private var list: PinnedContextList { model.pinnedContextList }

    /// A page whose kind went away, as after a refresh, falls back to Context.
    private var shownPage: ContextSheetPage {
        list.pages.contains(page) ? page : .context
    }

    private var manageMCPs: (() -> Void)? {
        guard allowsManagingServers, mcpConnectionsPage != nil, let organizationID = model.organizationID else { return nil }
        return { path.append(.mcpConnections(organizationID: organizationID)) }
    }

    /// Hidden for a chat the viewer cannot change, as its threshold card is.
    private var openCompactionSettings: (() -> Void)? {
        guard allowsManagingServers, compactionSettingsPage != nil, model.contextCompactAvailability != .hidden else { return nil }
        return { path.append(.compactionSettings) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if shownPage == .context {
                    ContextOverview(model: model, list: list, select: select, onCompacted: { dismiss() })
                } else {
                    ContextResourceSections(page: shownPage, list: list, onManageMCPs: manageMCPs)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .contextActionConfirmation(.clear, model: model) { dismiss() }
            // Each page starts at its top.
            .id(shownPage)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: ContextSheetRoute.self) { route in
                switch route {
                case .mcpConnections(let organizationID):
                    mcpConnectionsPage?.make(organizationID, true)
                case .compactionSettings:
                    compactionSettingsPage?.make()
                }
            }
        }
        .onChange(of: page) {
            // VoiceOver hears the new page's title, then reads on into it.
            isTitleFocused = true
        }
        .onAppear { model.clearContextSheetErrors() }
    }

    private func select(_ page: ContextSheetPage) {
        self.page = page
    }

    /// Fixed sides, not `.cancellationAction` and `.primaryAction`, which
    /// the system may arrange: on a device the close button showed on the
    /// trailing side and pushed the title off center.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(L10n.string("composer.context.close"), systemImage: "xmark") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        ToolbarItem(placement: .principal) {
            title
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu(L10n.string("composer.context.more"), systemImage: "ellipsis") {
                Button(L10n.string("composer.context.refresh"), systemImage: "arrow.clockwise") {
                    Task { await model.refreshContext() }
                }
                .disabled(model.isRefreshingContext || model.isOffline)
                if let manageMCPs {
                    Button(L10n.string("composer.context.manageMCPs"), systemImage: "server.rack", action: manageMCPs)
                }
                if let openCompactionSettings {
                    Button(L10n.string("composer.context.compactionSettings"), systemImage: "arrow.down.right.and.arrow.up.left", action: openCompactionSettings)
                }
                if showsClear {
                    Divider()
                    clearButton
                }
            }
        }
    }

    /// Hidden where Compact is: the read-only composer, a viewer, an
    /// archived chat.
    private var showsClear: Bool {
        allowsManagingServers && model.contextClearAvailability != .hidden
    }

    /// Disabled with the reason as its subtitle while the server would
    /// refuse it.
    private var clearButton: some View {
        let availability = model.contextClearAvailability
        let reason: String? = switch availability {
        case .running: model.isOffline ? L10n.string("composer.offline") : L10n.string("composer.context.compactHint")
        case .queued: L10n.string("composer.context.clearQueuedHint")
        case .hidden, .enabled: nil
        }
        return Button(role: .destructive) {
            // Its result shows on the Context page.
            page = .context
            model.askContextAction(.clear)
        } label: {
            Label(L10n.string("composer.context.clear"), systemImage: "eraser")
            if let reason { Text(verbatim: reason) }
        }
        .disabled(availability != .enabled)
    }

    @ViewBuilder private var title: some View {
        let pages = list.pages
        if pages.count > 1 {
            Menu {
                // Toggles rather than a picker: a menu's picker drops each
                // page's count.
                ForEach(pages, id: \.self) { page in
                    Toggle(isOn: Binding(get: { self.page == page }, set: { if $0 { self.page = page } })) {
                        Text(verbatim: list.title(of: page))
                        if let detail = list.detail(of: page) {
                            Text(verbatim: detail)
                        }
                    }
                }
            } label: {
                titleLabel(showsChevron: true)
            }
            .accessibilityLabel(list.title(of: shownPage))
            .accessibilityValue(titleAccessibilityValue)
            .accessibilityHint(L10n.string("composer.context.pageHint"))
            .accessibilityFocused($isTitleFocused)
        } else {
            titleLabel(showsChevron: false)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var titleAccessibilityValue: String {
        [list.detail(of: shownPage), model.contextProjectName].compactMap(\.self).joined(separator: ", ")
    }

    /// The bar holds the title at most at xxxLarge; past that the large
    /// content viewer shows it, and the subtitle steps aside.
    private func titleLabel(showsChevron: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(verbatim: list.title(of: shownPage))
                    .coderTextStyle(.rowTitle)
                if showsChevron {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityHidden(true)
                }
            }
            if let subtitle = model.contextProjectName, !typeSize.isAccessibilitySize {
                Text(verbatim: subtitle)
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .lineLimit(1)
        .foregroundStyle(CoderColor.contentPrimary)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer {
            Text(verbatim: list.title(of: shownPage))
        }
    }
}

enum ContextSheetRoute: Hashable {
    case mcpConnections(organizationID: String)
    case compactionSettings
}

extension ContextSheetPage {
    var systemImage: String {
        switch self {
        case .context: "gauge.with.dots.needle.33percent"
        case .files: "doc.text"
        case .skills: "bolt"
        case .mcp: "server.rack"
        case .acp: "cpu"
        }
    }
}

/// The Context page: usage, the pinned context's state, and a row for
/// each resource page.
private struct ContextOverview: View {
    @Bindable var model: ComposerModel
    let list: PinnedContextList
    let select: (ContextSheetPage) -> Void
    let onCompacted: () -> Void

    var body: some View {
        let usage = model.contextUsage
        let compact = model.contextCompactAvailability
        // The capsule sits beside the measured usage only.
        let showsCompact = compact != .hidden && usage?.usedTokens != nil && usage?.contextLimitTokens != nil
        Section {
            ContextUsageSummary(
                usage: usage,
                modelName: model.selectedModel?.displayName,
                compactionPercent: model.contextCompactionPercent,
                compactionLabel: model.contextCompactionLabel,
                notes: model.pinnedContextNotes
            ) {
                if showsCompact {
                    ContextCompactButton(model: model, onCompacted: onCompacted)
                }
            }
            if showsCompact, compact == .disabled, !model.isCompacting {
                Text(model.isOffline ? L10n.string("composer.offline") : L10n.string("composer.context.compactHint"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            ForEach([model.compactError, model.clearError].compactMap(\.self), id: \.self) { error in
                Text(verbatim: error)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L10n.string("composer.context.usage"))
        }
        if let usage, contextUsagePercent(usage) != nil, usage.estimated == true {
            ContextPanelSection {
                ContextAlertPanel(tone: .info, title: L10n.string("composer.context.estimated"), titleWeight: .regular) {
                    Text(L10n.string("composer.context.estimatedDetail"))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if let attention = model.pinnedContextAttention {
            ContextPanelSection {
                attentionPanel(attention)
            }
        }
        if let setting = model.contextCompactionSetting {
            ContextCompactionSection(model: model, setting: setting)
        }
        let kinds = list.pages.filter { $0 != .context }
        if !kinds.isEmpty {
            Section {
                ForEach(kinds, id: \.self) { kind in
                    Button { select(kind) } label: {
                        ContextKindRow(
                            title: list.title(of: kind),
                            detail: list.detail(of: kind),
                            systemImage: kind.systemImage,
                            hasIssues: list.hasIssues(on: kind)
                        )
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(L10n.string("composer.context.resources"))
            }
        }
    }

    /// The "Context changed" or "Context error" panel
    /// (`ContextUsageIndicator.tsx:683-711`).
    private func attentionPanel(_ attention: PinnedContextAttention) -> some View {
        ContextAlertPanel(
            tone: attention == .changed ? .warning : .error,
            title: L10n.string(attention == .changed ? "composer.context.changedTitle" : "composer.context.errorTitle")
        ) {
            Group {
                switch attention {
                case .changed: Text(L10n.string("composer.context.changedDetail"))
                case .error(let message): Text(verbatim: message)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Button { Task { await model.refreshContext() } } label: {
                ActionLabel(title: L10n.string("composer.context.refresh"), isLoading: model.isRefreshingContext, spinnerTint: CoderColor.contentPrimary)
            }
            .outlineActionStyle()
            .disabled(model.isRefreshingContext || model.isOffline)
            .accessibilityLabel(L10n.string("composer.context.refresh"))
            .padding(.top, 2)
        }
    }
}

/// The ring, "38% used" and "76K of 200K tokens · Sonnet 5.5", then the
/// compaction point (`ContextUsageIndicator.tsx:484-530`).
private struct ContextUsageSummary<Accessory: View>: View {
    let usage: ContextUsage?
    let modelName: String?
    let compactionPercent: Double?
    let compactionLabel: String?
    let notes: [String]
    @ViewBuilder let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let usage, usage.usedTokens != nil, usage.contextLimitTokens != nil {
            let percent = contextUsagePercent(usage)
            let level = contextUsageLevel(percentUsed: percent, compactionPercent: compactionPercent)
            let color = level.color
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 14))
            let outer = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 12))
            outer {
                layout {
                    ContextUsageDial(percentUsed: percent ?? 0, compactionPercent: compactionPercent, color: color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: L10n.format("composer.context.used", (usage.estimated == true ? "~" : "") + contextUsagePercentLabel(percent)))
                            .coderTextStyle(.heading)
                            .foregroundStyle(level == .normal ? CoderColor.contentPrimary : color)
                        meta(usage)
                            .coderTextStyle(.meta)
                            .foregroundStyle(CoderColor.contentSecondary)
                        if percent != nil, let compactionLabel {
                            Text(verbatim: compactionLabel)
                                .coderTextStyle(.meta)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(usage, percent: percent))
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                accessory
            }
            .padding(.vertical, 4)
        } else if usage != nil {
            Text(L10n.string("composer.context.unavailable"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("composer.context.notYet"))
                    .coderTextStyle(.callout)
                Text(L10n.string("composer.context.notYetDetail"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// "76K of 200K tokens · Sonnet 5.5" on one line, else the model on a
    /// line of its own without the dot, so no line starts or ends with it.
    @ViewBuilder private func meta(_ usage: ContextUsage) -> some View {
        let used = formatTokenCountCompact(usage.usedTokens)
        let limit = formatTokenCountCompact(usage.contextLimitTokens)
        let tokens = L10n.format("composer.context.tokens", used, limit)
        if let modelName, !modelName.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: L10n.format("composer.context.tokensModel", used, limit, modelName))
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: tokens)
                    // Two lines that keep both ends: a long ID differs at
                    // its end, and wrapped in the column beside the dial it
                    // broke into a line of its own for a lone "-".
                    Text(verbatim: modelName)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
        } else {
            Text(verbatim: tokens)
        }
    }

    private func accessibilityLabel(_ usage: ContextUsage, percent: Double?) -> String {
        var label = contextUsageAccessibilityLabel(usage, percentLabel: contextUsagePercentLabel(percent), notes: notes)
        if let modelName, !modelName.isEmpty { label += " " + modelName + "." }
        if percent != nil, let compactionLabel { label += " " + compactionLabel + "." }
        return label
    }
}

/// The usage ring with a tick at the compaction point. The track takes
/// the composer ring's treatment, so an empty ring still reads as a gauge.
private struct ContextUsageDial: View {
    let percentUsed: Double
    let compactionPercent: Double?
    let color: Color
    @ScaledMetric(relativeTo: .title2) private var scaledSize: CGFloat = 44

    var body: some View {
        let size = min(scaledSize, 64)
        let lineWidth = max(4, size / 9)
        ZStack {
            Circle()
                .inset(by: lineWidth / 2)
                .stroke(CoderColor.contentPrimary.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .inset(by: lineWidth / 2)
                .trim(from: 0, to: min(max(percentUsed, 0), 100) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            if let compactionPercent {
                // A radial mark across the stroke at the top, turned to the
                // compaction point.
                RoundedRectangle(cornerRadius: 1)
                    .fill(CoderColor.contentPrimary)
                    .frame(width: 3, height: lineWidth + 2)
                    .offset(y: -1)
                    .frame(width: size, height: size, alignment: .top)
                    .rotationEffect(.degrees(360 * min(max(compactionPercent, 0), 100) / 100))
            }
        }
        .frame(width: size, height: size)
        .padding(1)
        .accessibilityHidden(true)
    }
}

/// A resource page's row on Context: its title and count, and a warning
/// when some of its resources failed.
private struct ContextKindRow: View {
    let title: String
    let detail: String?
    let systemImage: String
    let hasIssues: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: systemImage)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(verbatim: title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if hasIssues {
                        PinnedContextGlyph(tone: .warning)
                            .accessibilityHidden(true)
                    }
                    if let detail {
                        Text(verbatim: detail)
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([detail, hasIssues ? L10n.string("composer.context.noteIssues") : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}
