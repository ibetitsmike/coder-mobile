import CoderModels
import DesignKit
import SwiftUI

/// "All projects" from the title menu (SPEC section 7): a searchable
/// picker, a sheet on compact width and a popover on regular.
struct AllProjectsSheet: View {
    let model: AgentsListModel
    let onSelect: (String?) -> Void
    let onNewProject: () -> Void
    @State private var search = ""
    @State private var toast: CoderToast?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let sections = model.allProjectsSections(search: search)
        NavigationStack {
            List {
                if search.isEmpty {
                    Section {
                        row(label: L10n.string("scope.all_chats"), projectID: nil) { EmptyView() }
                    }
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            self.row(label: row.label, projectID: row.id, activity: row.activity) {
                                ProjectIcon(name: row.project.name, icon: row.project.icon, size: CoderMetrics.listTileSize)
                            }
                            .contextMenu { pinButton(row.project, isPinned: section.id == "pinned") }
                        }
                    } header: {
                        if let title = section.title {
                            HStack {
                                Text(verbatim: title)
                                Spacer()
                                Text(verbatim: "\(section.rows.count)")
                            }
                        }
                    }
                }
                if sections.isEmpty, !search.isEmpty {
                    Text(L10n.string("scope.no_projects_found"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .environment(\.defaultMinListRowHeight, 46)
            .scrollContentBackground(.hidden)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .searchable(
                text: $search,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(L10n.format("scope.search_prompt", model.projects?.count ?? 0))
            )
            .navigationTitle(L10n.string("scope.projects"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.projectsAvailability == .loaded {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(L10n.string("scope.new_project"), systemImage: "plus", action: onNewProject)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .overlay(alignment: .top) {
            CoderToastOverlay(toast: $toast)
        }
        // The popover is wider at accessibility sizes, where 360 pt broke
        // a one-word name such as "Dashboard" inside the word.
        .frame(idealWidth: dynamicTypeSize.isAccessibilitySize ? 520 : 360, idealHeight: 520)
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func pinButton(_ project: ChatProject, isPinned: Bool) -> some View {
        if model.canPinProjects {
            Button(
                L10n.string(isPinned ? "scope.unpin_project" : "scope.pin_project"),
                systemImage: isPinned ? "pin.slash" : "pin"
            ) {
                model.setPinned(project, !isPinned) { message in
                    toast = CoderToast(style: .error, text: message)
                }
            }
        }
    }

    private func row(
        label: String, projectID: String?, activity: ProjectActivity? = nil, @ViewBuilder icon: () -> some View
    ) -> some View {
        let isOn = model.projectID == projectID
        return Button { onSelect(projectID) } label: {
            HStack(spacing: CoderMetrics.space12) {
                icon()
                Text(verbatim: label)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 2)
                    .truncationMode(.tail)
                    // A letter tile is text too; the separator starts here.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
                ProjectActivityMark(activity: activity)
                if isOn {
                    Image(systemName: "checkmark")
                        .foregroundStyle(CoderColor.contentPrimary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The app's row surface, on which the project tile shows; the
        // system's sheet row is the tile's own gray.
        .surfaceListRow(minHeight: 46)
        .accessibilityValue(ScopeMenuContent.value(activity))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// An amber "!" for a project that needs attention, a spinner for a
/// working one, a dot for an unread one.
struct ProjectActivityMark: View {
    let activity: ProjectActivity?

    var body: some View {
        switch activity {
        case .needsAttention:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(CoderColor.warning)
                .accessibilityHidden(true)
        case .working:
            ProgressView().controlSize(.small).accessibilityHidden(true)
        case .unread:
            Circle().fill(CoderColor.contentLink).frame(width: 8, height: 8).accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }
}
