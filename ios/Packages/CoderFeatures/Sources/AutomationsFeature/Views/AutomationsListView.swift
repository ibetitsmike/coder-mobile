import CoderAPI
import CoderModels
import DesignKit
import Foundation
import SwiftUI

public struct AutomationsListView<Page: View>: View {
    @Bindable var feed: AutomationFeed
    let acts: AutomationActs
    @Bindable var forms: AutomationForms
    let userID: String
    let isOffline: Bool
    let onOpenChat: (String) -> Void
    /// Replaces the push of `page` where the caller keeps the path.
    let onOpen: ((AutomationRef) -> Void)?
    /// The one open beside the list.
    let selected: AutomationRef?
    let page: (AutomationRef, Automation?) -> Page
    @State private var query = ""
    @State private var showsSearch = false
    @State private var showsFilter = false
    @FocusState private var searchFocused: Bool
    @Environment(\.shellLayout) private var layout
    @State private var opened: AutomationRef?
    @State private var question: AutomationQuestionAlert.AsAsked?
    private let texts = AutomationTexts()

    public init(
        feed: AutomationFeed,
        acts: AutomationActs,
        forms: AutomationForms,
        userID: String,
        isOffline: Bool,
        onOpenChat: @escaping (String) -> Void,
        onOpen: ((AutomationRef) -> Void)? = nil,
        selected: AutomationRef? = nil,
        @ViewBuilder page: @escaping (AutomationRef, Automation?) -> Page
    ) {
        self.feed = feed
        self.acts = acts
        self.forms = forms
        self.userID = userID
        self.isOffline = isOffline
        self.onOpenChat = onOpenChat
        self.onOpen = onOpen
        self.selected = selected
        self.page = page
    }

    public var body: some View {
        let reports = Array(acts.reports).sorted {
            $0.value.name.localizedCaseInsensitiveCompare($1.value.name) == .orderedAscending
        }
        return List {
            if layout == .compact, showsSearch {
                Section {
                    PageSearchField(
                        L10n.string("list.search"), clearLabel: L10n.string("list.search.clear"), text: $query,
                        isFocused: $searchFocused, onSubmit: { feed.filter.search = query },
                        onClear: { query = ""; feed.filter.search = "" }
                    )
                    .padding(.top, CoderMetrics.space8)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .onAppear { if query.isEmpty { searchFocused = true } }
                }
                .listSectionSpacing(CoderMetrics.space8)
                .listSectionMargins(.top, 0)
            }
            ForEach(reports, id: \.key) { entry in
                let ref = entry.key
                AutomationReportRow(
                    report: entry.value,
                    automation: feed.rows.first { $0.ref == ref },
                    showsName: true,
                    onOpenChat: onOpenChat,
                    onDismiss: { acts.dismiss(ref) }
                )
            }
            if feed.isUnavailable {
                ContentUnavailableView(
                    L10n.string("list.unavailable"),
                    systemImage: "clock.badge.xmark"
                )
                .listRowBackground(Color.clear)
            } else {
                if isOffline {
                    Text(L10n.string("list.offline"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if feed.organizationsFailed {
                    AutomationFailureRow(
                        text: L10n.string("list.failed"),
                        onRetry: { Task { await feed.refresh() } }
                    )
                }
                ForEach(feed.failedOrganizations) { organization in
                    AutomationFailureRow(
                        text: L10n.format("list.failedFor", AutomationFeed.label(organization)),
                        onRetry: { Task { await feed.refresh() } }
                    )
                }
                if layout == .compact {
                    group("filter.active", rows: feed.rows.filter(\.isEnabled))
                    group("filter.paused", rows: feed.rows.filter { !$0.isEnabled })
                } else {
                    ForEach(feed.shownOrganizations) { organization in
                        let rows = shown(feed.rows(of: organization.id))
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows) { automation in
                                    automationRow(automation)
                                }
                            } header: {
                                if feed.organizations.count > 1 {
                                    SectionLabel(AutomationFeed.label(organization))
                                }
                            }
                        }
                    }
                }
                if shown(feed.rows).isEmpty, !feed.isLoaded, !feed.organizationsFailed, !isOffline {
                    ProgressView().frame(maxWidth: .infinity).surfaceListRow()
                }
                if feed.isLoaded, shown(feed.rows).isEmpty, feed.failedOrganizations.isEmpty {
                    let hasFilter = !feed.filter.search.isEmpty || hasStateFilter
                    ContentUnavailableView {
                        Label(
                            L10n.string(hasFilter ? "list.noMatches" : "list.empty"),
                            systemImage: hasFilter ? "magnifyingglass" : "clock.arrow.2.circlepath"
                        )
                    } description: {
                        Text(L10n.string(
                            hasFilter ? "list.noMatches.description" : "list.empty.description"
                        ))
                    } actions: {
                        if !hasFilter, forms.canCreate {
                            Button(L10n.string("form.new"), systemImage: "plus") { forms.create() }
                                .disabled(isOffline)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .pageHeaderTitle(L10n.string("list.title"))
        .modifier(WideSearch(isOn: layout == .regular, text: $query))
        .onAppear {
            query = feed.filter.search
            showsSearch = !query.isEmpty
        }
        .task(id: query) {
            if query != feed.filter.search {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                feed.filter.search = query
            }
        }
        .task(id: isOffline) {
            if !isOffline { await forms.loadCanCreate() }
        }
        .task(id: Load(filter: feed.filter, organizationID: feed.organizationID, isOffline: isOffline)) {
            if isOffline { return }
            await feed.poll()
        }
        .refreshable { await feed.refresh() }
        .modifier(AutomationQuestionAlert(
            question: $question,
            acts: acts,
            userID: userID,
            isUnsure: question.map { acts.unsureRuns.contains($0.automation.ref) } ?? false
        ))
        .toolbar {
            if layout == .compact { header } else if !feed.isUnavailable { wideToolbar }
        }
        .sheet(isPresented: $showsFilter) { AutomationFilterSheet(feed: feed) }
        .navigationDestination(item: $opened) { ref in
            page(ref, feed.rows.first { $0.ref == ref })
        }
    }

    @ViewBuilder
    private func group(_ title: String, rows: [Automation]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { automationRow($0) }
            } header: {
                SectionLabel(L10n.string(title))
            }
        }
    }

    @ToolbarContentBuilder
    private var header: some ToolbarContent {
        PageHeader(
            title: L10n.string("list.title"),
            search: feed.isUnavailable ? nil : .init(label: L10n.string("list.search")) {
                withAnimation { showsSearch.toggle() }
                if !showsSearch { query = ""; feed.filter.search = "" }
            },
            filter: feed.isUnavailable ? nil : .init(
                label: L10n.string("list.filter"), isActive: hasStateFilter,
                value: AutomationFilterSheet.summary(feed)
            ) { showsFilter = true }
        )
    }

    @ToolbarContentBuilder
    private var wideToolbar: some ToolbarContent {
        if forms.canCreate {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.string("form.new"), systemImage: "plus") { forms.create() }
                    .disabled(isOffline)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker(L10n.string("filter.state"), selection: $feed.enabledFilter) {
                    Text(L10n.string("filter.all")).tag(Bool?.none)
                    Text(L10n.string("filter.enabled")).tag(Bool?.some(true))
                    Text(L10n.string("filter.paused")).tag(Bool?.some(false))
                }
                AutomationScopeFilters(feed: feed)
            } label: {
                Label(
                    L10n.string("list.filter"),
                    systemImage: hasStateFilter
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
                )
            }
        }
    }

    @ViewBuilder
    private func automationRow(_ automation: Automation) -> some View {
        let rows = actionRows(automation)
        let editReason = AutomationActionRow.editReason(
            for: automation, access: feed.access(for: automation), accessFailed: feed.accessFailed,
            userID: userID, isOffline: isOffline, isBusy: feed.busy.contains(automation.ref)
        )
        Button {
            if let onOpen { onOpen(automation.ref) } else { opened = automation.ref }
        } label: {
            HStack(alignment: .top, spacing: CoderMetrics.space8) {
                AutomationRowView(automation: automation, userID: userID, now: .now)
                Spacer(minLength: 0)
                if let act = acts.running[automation.ref] {
                    ProgressView()
                        .accessibilityLabel(texts.progress(act))
                } else {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(automation.ref == selected ? .isSelected : [])
        .surfaceListRow(background: automation.ref == selected ? CoderColor.surfaceQuaternary.opacity(0.5) : CoderColor.surfaceSecondary)
        .contextMenu {
            AutomationActionButtons(
                rows: rows, editReason: editReason, onEdit: { forms.edit(automation) }
            ) { act in choose(act, automation) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if rows.first(where: { $0.act == .delete })?.isEnabled == true {
                Button(texts.label(.delete), systemImage: "trash") {
                    choose(.delete, automation)
                }
                .tint(CoderColor.destructive)
            }
        }
    }

    private func actionRows(_ automation: Automation) -> [AutomationActionRow] {
        AutomationActionRow.rows(
            for: automation,
            access: feed.access(for: automation),
            accessFailed: feed.accessFailed,
            userID: userID,
            isOffline: isOffline,
            isBusy: feed.busy.contains(automation.ref)
        )
    }

    private func choose(_ act: AutomationAct, _ automation: Automation) {
        switch act {
        case .run:
            question = AutomationQuestionAlert.AsAsked(kind: .run, automation: automation)
        case .delete:
            question = AutomationQuestionAlert.AsAsked(kind: .delete, automation: automation)
        case .pause, .resume:
            acts.start(automation, act)
        }
    }

    private var enabledFilter: Bool? { layout == .regular ? feed.enabledFilter : nil }

    private func shown(_ rows: [Automation]) -> [Automation] {
        rows.filter { enabledFilter == nil || $0.isEnabled == enabledFilter }
    }

    private var hasStateFilter: Bool {
        enabledFilter != nil || feed.filter.isMine || feed.organizationID != nil
    }

    private struct Load: Hashable {
        let filter: AutomationFilter
        let organizationID: String?
        let isOffline: Bool
    }
}

private struct WideSearch: ViewModifier {
    let isOn: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isOn {
            content.searchable(
                text: $text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.string("list.search")
            )
        } else {
            content
        }
    }
}
