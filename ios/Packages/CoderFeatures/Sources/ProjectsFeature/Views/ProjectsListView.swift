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
    /// The project open beside the list on regular.
    let selectedProjectID: String?
    /// Of the projects that have some, as far as the app knows.
    let automationCounts: [String: Int]
    @State private var query = ""
    @State private var showsSearch = false
    @FocusState private var searchFocused: Bool
    @Environment(\.shellLayout) private var layout

    public init(
        model: ProjectsListModel,
        selectedProjectID: String? = nil,
        automationCounts: [String: Int] = [:],
        onDeleted: @escaping (String) -> Void = { _ in },
        onOpenProject: @escaping (ChatProject) -> Void
    ) {
        self.model = model
        self.selectedProjectID = selectedProjectID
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
        List {
            content
        }
        .safeAreaInset(edge: .top, spacing: 0) { wideTitle }
        .placeListStyle()
        .scrollContentBackground(.hidden)
        .scrollTopFade()
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .pageHeaderTitle(L10n.string("list.title"))
        .toolbar { PageHeader(title: L10n.string("list.title")) }
        // On regular the list leads the pane under the shell's top bar.
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .refreshable { await model.refresh() }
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
                ProjectLoadErrorView(error: error, onRetry: model.retry).listRowBackground(Color.clear)
            }
        } else if model.isLoading {
            Section {
                ForEach(0..<3, id: \.self) { _ in TileRowPlaceholder().surfaceListRow() }
            }
        } else if sections.isEmpty, !query.isEmpty {
            ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
        } else if sections.isEmpty {
            Section {
                emptyState
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CoderMetrics.space24)
                    .listRowBackground(Color.clear)
            }
        } else {
            ForEach(sections) { section in
                Section {
                    ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                        projectRow(row, index: index, of: section)
                    }
                } header: {
                    if !section.title.isEmpty { PlaceSectionLabel(section.title) }
                }
            }
        }
    }

    private func projectRow(_ row: ProjectsListModel.Row, index: Int, of section: ProjectsListModel.Section) -> some View {
        Button { onOpenProject(row.project) } label: {
            Group {
                if layout == .regular {
                    ProjectCountsRow(row: row, automations: automationCounts[row.id] ?? 0)
                } else {
                    ProjectRowView(row: row)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRow(CardPosition(index: index, count: section.rows.count), isSelected: row.project.id == selectedProjectID, in: layout)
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

/// One project in the regular layout: its name over its counts, and what is new at the end.
struct ProjectCountsRow: View {
    let row: ProjectsListModel.Row
    let automations: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isStatusStale) private var isStatusStale

    var body: some View {
        // At accessibility sizes the text has the row's width.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        return TimelineView(.periodic(from: .now, by: 30)) { context in
            layout {
                ProjectIcon(name: row.project.name, icon: row.project.icon)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: CoderMetrics.space4) {
                        Text(verbatim: row.project.name)
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if row.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    HStack(spacing: CoderMetrics.space4) {
                        Text(verbatim: ProjectsListModel.counts(row, automations: automations))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if row.project.memberCount > 0, !ProjectsListModel.isOwnerOnly(row.project) {
                            Text(verbatim: "·")
                            Image(systemName: "person.2").imageScale(.small)
                        }
                    }
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                }
                if !isLarge { Spacer(minLength: 0) }
                news
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [row.project.name, row.project.description].filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: ProjectsListModel.counts(row, automations: automations) + ". " + ProjectsListModel.describe(row, now: context.date)))
            .accessibilityAddTraits(.isButton)
        }
    }

    private var news: some View {
        HStack(spacing: CoderMetrics.space8) {
            switch row.activity {
            case .needsAttention: Image(systemName: "exclamationmark.circle").foregroundStyle(CoderColor.warning)
            case .thinking where !isStatusStale: WorkingSpinner(size: 14)
            default: EmptyView()
            }
            if row.unreadCount > 0 {
                Text(row.unreadCount, format: .number)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Circle().fill(CoderColor.contentLink).frame(width: 8, height: 8)
            }
        }
    }
}

/// One project (`ProjectCard.tsx`): tile, name, description, then its
/// activity, who it is shared with and when it was last active.
struct ProjectRowView: View {
    let row: ProjectsListModel.Row
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the tile sits above the text and the
        // chevron goes, so the name keeps the row's width.
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        TimelineView(.periodic(from: .now, by: 30)) { context in
            layout {
                ProjectIcon(name: row.project.name, icon: row.project.icon)
                VStack(alignment: .leading, spacing: 2) {
                    name
                    if !row.project.description.isEmpty {
                        Text(verbatim: row.project.description)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(2)
                    }
                    ProjectRowMetadata(row: row, now: context.date)
                        .padding(.top, 2)
                }
                .layoutPriority(1)
                if !isLarge {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, CoderMetrics.space4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [row.project.name, row.project.description].filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: ProjectsListModel.describe(row, now: context.date)))
            .accessibilityAddTraits(.isButton)
        }
    }

    private var name: some View {
        HStack(spacing: CoderMetrics.space4) {
            Text(verbatim: row.project.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            if row.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        // A letter tile is text too; the separator starts at the name
        // whether the tile is a letter or an image.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

/// The row's metadata line. A part that does not fit moves to the next
/// line rather than truncate (the web card's line truncates instead).
struct ProjectRowMetadata: View {
    let row: ProjectsListModel.Row
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isStatusStale) private var isStatusStale
    @ScaledMetric(relativeTo: .caption) private var markSize: CGFloat = 12

    var body: some View {
        FlowRow(spacing: CoderMetrics.space12, lineSpacing: 2) {
            activity
            members
            time
        }
        .coderTextStyle(.caption)
        .foregroundStyle(CoderColor.contentSecondary)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    }

    private var activity: some View {
        HStack(spacing: CoderMetrics.space4) {
            activityIcon
            Text(verbatim: ProjectsListModel.label(row.activity))
        }
    }

    @ViewBuilder private var members: some View {
        if let members = ProjectsListModel.members(row.project) {
            HStack(spacing: CoderMetrics.space4) {
                Image(systemName: ProjectsListModel.isOwnerOnly(row.project) ? "lock" : "person.2")
                    .imageScale(.small)
                Text(verbatim: members)
            }
        }
    }

    @ViewBuilder private var time: some View {
        if let last = row.lastActivityAt {
            Text(verbatim: shortRelativeTime(last, now: now))
        }
    }

    @ViewBuilder private var activityIcon: some View {
        switch row.activity {
        case .needsAttention:
            Image(systemName: "exclamationmark.circle")
                .imageScale(.small)
                .foregroundStyle(CoderColor.warning)
        case .thinking:
            if isStatusStale {
                EmptyView()
            } else {
                WorkingSpinner(size: markSize)
            }
        case .unread:
            Circle().fill(CoderColor.contentLink).frame(width: markSize / 2, height: markSize / 2)
        case .read, .noChats:
            EmptyView()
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
