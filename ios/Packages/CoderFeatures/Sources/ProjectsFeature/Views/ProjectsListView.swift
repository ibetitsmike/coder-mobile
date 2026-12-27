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
    @Environment(\.shellLayout) private var layout

    public init(
        model: ProjectsListModel,
        selectedProjectID: String? = nil,
        onDeleted: @escaping (String) -> Void = { _ in },
        onOpenProject: @escaping (ChatProject) -> Void
    ) {
        self.model = model
        self.selectedProjectID = selectedProjectID
        self.onDeleted = onDeleted
        self.onOpenProject = onOpenProject
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.ProjectsList")
#endif
        List {
            Section {
                if layout == .compact {
                    Text(L10n.string("list.intro"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .padding(.bottom, CoderMetrics.space12)
                }
                Picker(L10n.string("list.title"), selection: $model.tab) {
                    Text(L10n.string("list.tab.yours")).tag(ProjectsListModel.Tab.yours)
                    Text(L10n.string("list.shared")).tag(ProjectsListModel.Tab.shared)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            content
        }
        .listStyle(.insetGrouped)
        .paneListMargins()
        .scrollContentBackground(.hidden)
        .scrollTopFade()
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("list.title"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.presentCreateForm() } label: {
                    Image(systemName: "plus").foregroundStyle(CoderColor.contentPrimary)
                }
                .accessibilityLabel(L10n.string("list.new"))
                .disabled(!model.canCreate)
            }
        }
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

    @ViewBuilder private var content: some View {
        let sections = model.sections
        if let error = model.loadError {
            Section {
                ProjectLoadErrorView(error: error, onRetry: model.retry).listRowBackground(Color.clear)
            }
        } else if model.isLoading {
            Section {
                ForEach(0..<3, id: \.self) { _ in ProjectRowPlaceholder().surfaceListRow() }
            }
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
                    if !section.title.isEmpty { SectionLabel(section.title) }
                }
            }
            // Regular puts New Project in the shell's top bar (screen 31).
            if layout == .compact, model.tab == .yours {
                Section {
                    newProjectButton
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
    }

    private func projectRow(_ row: ProjectsListModel.Row, index: Int, of section: ProjectsListModel.Section) -> some View {
        Button { onOpenProject(row.project) } label: {
            ProjectRowView(row: row).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .surfaceListRow(background: row.project.id == selectedProjectID ? CoderColor.surfaceQuaternary.opacity(0.5) : CoderColor.surfaceSecondary)
        // `ProjectActionsMenuItems`: pin, move, edit, then delete.
        .contextMenu {
            if model.canPin {
                pinButton(row)
                if row.isPinned {
                    if index > 0 {
                        Button(L10n.string("pin.moveUp"), systemImage: "arrow.up") { model.movePinned(row.id, by: -1) }
                    }
                    if index < section.rows.count - 1 {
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
        let yours = model.tab == .yours
        VStack(spacing: CoderMetrics.space8) {
            Text(L10n.string(yours ? "list.empty.yours.title" : "list.empty.shared.title"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(L10n.string(yours ? "list.empty.yours.description" : "list.empty.shared.description"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
            if yours {
                newProjectButton.padding(.top, CoderMetrics.space4)
            }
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

struct ProjectRowPlaceholder: View {
    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).fill(CoderColor.surfaceTertiary)
                .frame(width: CoderMetrics.tileSize, height: CoderMetrics.tileSize)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 140, height: 12)
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 200, height: 10)
            }
            Spacer()
        }
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}

struct ProjectLoadErrorView: View {
    let error: (any Error)?
    var fallback: String = L10n.string("error.generic")
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            let apiError = error as? APIError
            Text(verbatim: apiError?.message ?? fallback)
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
            if let detail = apiError?.detail {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Button(L10n.string("error.retry"), action: onRetry)
                .secondaryActionStyle()
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
