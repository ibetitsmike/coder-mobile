import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

/// Screen 15, the project list (docs/10 screen 15, `ProjectsPageView.tsx`).
public struct ProjectsListView: View {
    @Bindable var model: ProjectsListModel
    let onOpenProject: (ChatProject) -> Void
    /// After a delete from the list, with the project's ID.
    let onDeleted: (String) -> Void
    /// Only in the wide layout: what is open beside the list, and the chats below the projects.
    let column: ProjectColumn?
    /// Of the projects that have some, as far as the app knows.
    let automationCounts: [String: Int]
    @State private var query = ""
    @State private var showsSearch = false
    @FocusState private var searchFocused: Bool
    @Environment(\.shellLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cycleChat) private var cycleChat
    @Environment(\.selectedChatID) private var selectedChatID

    public init(
        model: ProjectsListModel,
        column: ProjectColumn? = nil,
        automationCounts: [String: Int] = [:],
        onDeleted: @escaping (String) -> Void = { _ in },
        onOpenProject: @escaping (ChatProject) -> Void
    ) {
        self.model = model
        self.column = column
        self.automationCounts = automationCounts
        self.onDeleted = onDeleted
        self.onOpenProject = onOpenProject
    }

    /// On regular the navigation bar is hidden.
    @ViewBuilder
    private var wideTitle: some View {
        if layout == .regular {
            VStack(spacing: 0) {
                SidebarTitleRow(L10n.string("list.title"), search: .init(label: L10n.string("list.search"), open: toggleSearch))
                if showsSearch {
                    PageSearchField(
                        L10n.string("list.search"), clearLabel: L10n.string("list.search.clear"), text: $query,
                        isFocused: $searchFocused, onSubmit: {}, onClear: { query = "" }
                    )
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.bottom, CoderMetrics.space8)
                    .onAppear { searchFocused = true }
                }
            }
            .background(CoderColor.surfacePrimary)
        }
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.ProjectsList")
#endif
        ScrollViewReader { proxy in
            list
                .onAppear { column?.state.columnAppears(with: column?.openItem) }
                .onDisappear { column?.state.stopRevealing() }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { column?.state.stopRevealing() }
                }
                .onChange(of: revealStep, initial: true) { _, step in take(step, proxy) }
                .onChange(of: cycleChat) { old, new in
                    guard let column, let row = columnRows.neighbor(of: selectedChatID, forward: new > old, wrap: true) else { return }
                    proxy.scrollTo(row.id)
                    column.open(row.chat)
                }
        }
    }

    /// What brings the row of the open chat into view.
    private var revealStep: ProjectColumnState.Step? {
        guard let state = column?.state, let item = state.revealing else { return nil }
        return state.step(in: chats(of: item.projectID))
    }

    private func take(_ step: ProjectColumnState.Step?, _ proxy: ScrollViewProxy) {
        guard let state = column?.state, let item = state.revealing else { return }
        switch step {
        case nil, .wait: break
        case .loadPage: state.loadPage(of: chats(of: item.projectID))
        case .stop: state.stopRevealing()
        case .scroll(let id):
            state.stopRevealing()
            // The rows say after their layout whether they are in view.
            Task { @MainActor in
                if state.rowInView != id { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 1.0 / 3)) }
            }
        }
    }

    /// The chats that the column shows, in its order.
    private var columnRows: [ProjectColumnRow] {
        guard let state = column?.state else { return [] }
        return shownGroups.flatMap(\.rows).filter { state.ids.contains($0.id) }
            .flatMap { chats(of: $0.id).rows(expanded: state.chatIDs) ?? [] }
    }

    private var list: some View {
        List {
            content
        }
        .safeAreaInset(edge: .top, spacing: 0) { wideTitle }
        .placeListStyle()
        .scrollTopFade()
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .pageHeaderTitle(L10n.string("list.title"))
        .toolbar { PageHeader(title: L10n.string("list.title")) }
        // On regular the list draws its own title.
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .refreshable {
            for id in expandedIDs { model.cache.invalidate(.key(chats(of: id).key)) }
            await model.refresh()
        }
        // One task for each open project, so that opening one reads nothing of the others again.
        .background {
            ForEach(expandedIDs, id: \.self) { id in
                Color.clear.task {
                    await model.cache.observeUntilCancelled { $0.observe(chats(of: id).query) }
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $model.form) { form in
            ProjectFormSheet(model: form) { project in
                model.form = nil
                if form.isCreate { onOpenProject(project) }
            }
        }
        .sheet(item: $model.deleting) { project in
            DeleteProjectSheet(projectName: project.name, isDeleting: { model.isDeleting }, delete: { await model.delete(project) }) { deleted in
                model.deleting = nil
                if deleted { onDeleted(project.id) }
            }
        }
        .overlay(alignment: .top) {
            CoderToastOverlay(toast: $model.toast)
        }
    }

    private func toggleSearch() {
        withAnimation { showsSearch.toggle() }
        if !showsSearch { query = "" }
    }

    private var shownGroups: [ProjectsListModel.Section] {
        guard !query.isEmpty else { return model.groups }
        return model.groups.compactMap { group in
            var group = group
            group.rows.removeAll { !$0.project.name.localizedStandardContains(query) }
            return group.rows.isEmpty ? nil : group
        }
    }

    @ViewBuilder private var content: some View {
        let sections = shownGroups
        if let error = model.loadError {
            Section {
                ProjectLoadErrorView(error: error, onRetry: model.retry).flatListItem()
            }
        } else if model.isLoading {
            Section {
                ForEach(0..<3, id: \.self) { _ in FlatRowPlaceholder(markSize: RowTile.size) }
            }
        } else if sections.isEmpty, !query.isEmpty {
            ContentUnavailableView.search(text: query).flatListItem()
        } else if sections.isEmpty {
            Section {
                emptyState
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CoderMetrics.space24)
                    .flatListItem()
            }
        } else {
            ForEach(sections) { section in
                Section {
                    ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                        projectRow(row, index: index, of: section)
                        if let column, column.state.ids.contains(row.id) {
                            ProjectColumnChats(chats: chats(of: row.id), column: column, chatCount: row.chatCount)
                        }
                    }
                } header: {
                    if !section.title.isEmpty { ListHeading(section.title) }
                }
            }
        }
    }

    private func projectRow(_ row: ProjectsListModel.Row, index: Int, of section: ProjectsListModel.Section) -> some View {
        Button { open(row.project) } label: {
            ProjectRowView(
                row: row, automations: automationCounts[row.id] ?? 0,
                isExpanded: column.map { $0.state.ids.contains(row.id) },
                toggle: { withAnimation(reduceMotion ? nil : .default) { column?.state.toggle(row.id) } }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatRowButtonStyle())
        .flatRow(isSelected: isFilled(row.id))
        // `ProjectActionsMenuItems`: pin, move, edit, then delete.
        .contextMenu {
            if model.canPin {
                pinButton(row)
                if row.isPinned {
                    if index > 0 {
                        Button(L10n.string("pin.moveUp"), systemImage: "arrow.up") { model.movePinned(row.id, by: -1) }
                    }
                    if index + 1 < section.rows.count, section.rows[index + 1].isPinned {
                        Button(L10n.string("pin.moveDown"), systemImage: "arrow.down") { model.movePinned(row.id, by: 1) }
                    }
                }
            }
            if row.project.permissions.update { editButton(row) }
            if row.project.permissions.delete {
                Divider()
                deleteButton(row)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if model.canPin { pinButton(row).tint(CoderColor.contentLink) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // The app tint is white, which the role does not override.
            if row.project.permissions.delete { deleteButton(row).tint(CoderColor.destructive) }
            if row.project.permissions.update { editButton(row).tint(CoderColor.surfaceQuaternary) }
        }
    }

    /// Without the projects that are gone.
    private var expandedIDs: [String] {
        guard let column else { return [] }
        return (model.projects ?? []).map(\.id).filter(column.state.ids.contains)
    }

    private func chats(of projectID: String) -> ProjectChats {
        ProjectChats(projectID: projectID, cache: model.cache, service: model.service, currentUserID: model.currentUserID)
    }

    private func open(_ project: ChatProject) {
        withAnimation(reduceMotion ? nil : .default) { column?.state.open(project.id) }
        onOpenProject(project)
    }

    private func isFilled(_ projectID: String) -> Bool {
        guard let column, let item = column.openItem, item.projectID == projectID else { return false }
        guard column.state.ids.contains(projectID) else { return true }
        return item.filledChat(shown: (chats(of: projectID).rows(expanded: column.state.chatIDs) ?? []).map(\.id)) == nil
    }

    private func pinButton(_ row: ProjectsListModel.Row) -> some View {
        Button(
            L10n.string(row.isPinned ? "pin.unpin" : "pin.pin"),
            systemImage: row.isPinned ? "pin.slash" : "pin"
        ) {
            model.setPinned(row.project, !row.isPinned)
        }
    }

    private func editButton(_ row: ProjectsListModel.Row) -> some View {
        Button(L10n.string("page.edit"), systemImage: "pencil") { model.presentEditForm(row.project) }
    }

    private func deleteButton(_ row: ProjectsListModel.Row) -> some View {
        Button(L10n.string("page.delete"), systemImage: "trash", role: .destructive) { model.deleting = row.project }
    }

    /// The tab's empty state (`ProjectsPageView.tsx`).
    @ViewBuilder private var emptyState: some View {
        VStack(spacing: CoderMetrics.space8) {
            Text(L10n.string("list.empty.yours.title"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(L10n.string("list.empty.yours.description"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
            newProjectButton.padding(.top, CoderMetrics.space4)
        }
        .multilineTextAlignment(.center)
    }

    private var newProjectButton: some View {
        Button { model.presentCreateForm() } label: {
            Label(L10n.string("list.newProject"), systemImage: "plus").frame(maxWidth: .infinity)
        }
        .secondaryActionStyle()
        .disabled(!model.canCreate)
    }
}

/// One project: its tile, the name, then what is new and the counts. The
/// description, the members and the last activity are on its page.
struct ProjectRowView: View {
    let row: ProjectsListModel.Row
    let automations: Int
    /// Nil for a row without a chevron.
    var isExpanded: Bool?
    var toggle: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isStatusStale) private var isStatusStale

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: CoderMetrics.space12) {
                RowTile(letters: String(row.project.name.prefix(1)), icon: row.project.icon)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: CoderMetrics.space4) {
                        Text(verbatim: row.project.name)
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .lineLimit(1, atAccessibilitySizes: nil)
                        if row.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let isExpanded {
                    // The row keeps its height.
                    RowDisclosure(isExpanded: isExpanded, toggle: toggle)
                        .accessibilityLabel(Self.toggleLabel(isExpanded))
                        .padding(.vertical, -2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [row.project.name, row.project.description].filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: expansion + counts + ". " + ProjectsListModel.describe(row, now: context.date)))
            .accessibilityAddTraits(.isButton)
            .accessibilityActions {
                if let isExpanded { Button(Self.toggleLabel(isExpanded), action: toggle) }
            }
        }
    }

    static func toggleLabel(_ isExpanded: Bool) -> String {
        L10n.string(isExpanded ? "column.hideChats" : "column.showChats")
    }

    static func stateLabel(_ isExpanded: Bool) -> String {
        L10n.string(isExpanded ? "column.expanded" : "column.collapsed")
    }

    private var expansion: String { isExpanded.map { Self.stateLabel($0) + ". " } ?? "" }

    private var counts: String { ProjectsListModel.counts(row, automations: automations) }

    private var details: some View {
        RowDetails {
            switch row.activity {
            case .needsAttention:
                part(ProjectsListModel.label(row.activity)) { Image(systemName: "exclamationmark.circle").imageScale(.small) }
                    .foregroundStyle(CoderColor.warning)
                    .rowDetailRank(.text)
            case .thinking where !isStatusStale:
                part(ProjectsListModel.label(row.activity)) { WorkingSpinner(color: CoderColor.contentSecondary, size: 12) }
                    .rowDetailRank(.text)
            default: EmptyView()
            }
            if row.unreadCount > 0 {
                part(ProjectsListModel.label(.unread(row.unreadCount))) {
                    Circle().fill(CoderColor.contentLink).frame(width: 8, height: 8)
                }
            }
            HStack(spacing: 6) {
                Text(verbatim: counts)
                if row.project.memberCount > 0, !ProjectsListModel.isOwnerOnly(row.project) {
                    Image(systemName: "person.2").imageScale(.small)
                }
            }
            .rowDetailRank(.name)
        }
    }

    private func part(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 6) {
            mark()
            Text(verbatim: text)
        }
    }
}

struct ProjectLoadErrorView: View {
    let error: (any Error)?
    var fallback: String = L10n.string("error.generic")
    let onRetry: () -> Void

    var body: some View {
        let apiError = error as? APIError
        RetryNotice(title: apiError?.message ?? fallback, detail: apiError?.detail, retryTitle: L10n.string("error.retry"), onRetry: onRetry)
    }
}
