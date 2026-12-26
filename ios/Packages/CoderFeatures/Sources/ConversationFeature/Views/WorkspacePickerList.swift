import CoderModels
import DesignKit
import SwiftUI

/// `WorkspacePickerList` (`AgentChatInput.tsx:1494-1565`): the user's
/// workspaces, searchable by name. A workspace in another organization than
/// the chat is disabled unless it is the selected one.
struct WorkspacePickerList: View {
    let workspaces: [Workspace]
    let selectedID: String?
    let isSelectable: (Workspace) -> Bool
    var footer: String?
    var onCreate: (() -> Void)?
    let onSelect: (Workspace) -> Void
    @State private var query = ""

    var body: some View {
        List {
            if let onCreate {
                Button(action: onCreate) {
                    Label(L10n.string("newChat.workspace.create"), systemImage: "plus")
                        .foregroundStyle(CoderColor.contentLink)
                }
            }
            Section {
                rows
            } footer: {
                if let footer { Text(verbatim: footer) }
            }
        }
        .searchable(text: $query, prompt: L10n.string("newChat.workspace.search"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    @ViewBuilder
    private var rows: some View {
        let matches = workspaces.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        if matches.isEmpty {
            Text(L10n.string("newChat.workspace.empty")).foregroundStyle(CoderColor.contentSecondary)
        }
        ForEach(matches) { workspace in
            let selectable = isSelectable(workspace)
            Button {
                onSelect(workspace)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    PickerRow(title: workspace.name, isSelected: workspace.id == selectedID)
                    if !selectable {
                        Text(L10n.string("newChat.workspace.otherOrganization"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            .disabled(!selectable)
        }
    }
}

struct PickerRow<Leading: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack {
            leading
            Text(verbatim: title)
                .foregroundStyle(CoderColor.contentPrimary)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                .frame(maxWidth: .infinity, alignment: .leading)
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension PickerRow where Leading == EmptyView {
    init(title: String, isSelected: Bool) {
        self.init(title: title, isSelected: isSelected) { EmptyView() }
    }
}

/// The plus menu's "Attach workspace" (docs/07 section 3.7). The web swaps
/// the menu for the list below `md`; here the list is a sheet. Picking a row
/// binds it, or unbinds the bound one, and closes the sheet.
struct ComposerWorkspacePicker: View {
    @Bindable var model: ComposerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let workspaces = model.workspaceOptions {
                    WorkspacePickerList(
                        workspaces: workspaces,
                        selectedID: model.attachedWorkspaceID,
                        isSelectable: model.isWorkspaceSelectable
                    ) { workspace in
                        Task { await model.toggleWorkspace(workspace) }
                        dismiss()
                    }
                } else if let error = model.workspaceOptionsError {
                    ContentUnavailableView {
                        Text(verbatim: error)
                    } actions: {
                        Button(L10n.string("composer.attachWorkspace.retry")) { Task { await model.retryWorkspaceOptions() } }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(L10n.string("composer.attachWorkspace"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("attachment.done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
