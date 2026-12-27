import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

extension View {
    /// The presentations the chat actions open: rename, move, share, the
    /// archive and delete confirmation, and the toast banner. Apply once at
    /// the root of the signed-in shell.
    public func chatActionsPresentations(_ actions: ChatActionsModel) -> some View {
        modifier(ChatActionsPresentations(actions: actions))
    }
}

struct ChatActionsPresentations: ViewModifier {
    @Bindable var actions: ChatActionsModel

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.renaming) { model in
                RenameChatSheet(model: model)
            }
            .sheet(item: $actions.moving) { chat in
                MoveToProjectSheet(chat: chat, actions: actions)
            }
            .sheet(item: $actions.sharing) { model in
                ChatSharingSheet(model: model)
            }
            .sheet(item: $actions.deleteConfirmation) { confirmation in
                ArchiveAndDeleteSheet(confirmation: confirmation, actions: actions)
            }
            .overlay(alignment: .top) {
                CoderToastOverlay(toast: $actions.toast)
            }
    }
}

// MARK: Rename (docs/06 section 5.3)

struct RenameChatSheet: View {
    let model: RenameChatModel
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        L10n.string("rename.field"),
                        text: Binding(get: { model.title }, set: { model.userEdited($0) }),
                        selection: $selection
                    )
                    .focused($focused)
                    .disabled(model.isInputDisabled)
                    .submitLabel(.done)
                    .onSubmit(save)
                    Button(action: model.generate) {
                        HStack {
                            Label(L10n.string("rename.generate"), systemImage: "sparkles")
                            if model.isGenerating {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!model.canGenerate)
                } footer: {
                    if let error = model.generateError {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: error.message)
                            if let detail = error.detail { Text(verbatim: detail) }
                        }
                        .foregroundStyle(CoderColor.destructive)
                    }
                }
            }
            .navigationTitle(L10n.string("rename.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("common.cancel"), role: .cancel) {
                        model.close()
                        dismiss()
                    }
                    .disabled(model.isRenaming)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isRenaming {
                        ProgressView()
                    } else {
                        Button(L10n.string("common.save"), action: save)
                            .disabled(!model.canSave)
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(model.isRenaming)
        .onAppear {
            focused = true
            selectAll()
        }
        .onChange(of: model.selectAllRequest) { selectAll() }
        .onDisappear { model.close() }
    }

    private func selectAll() {
        let title = model.title
        selection = TextSelection(range: title.startIndex..<title.endIndex)
    }

    private func save() {
        guard model.canSave else { return }
        Task {
            if await model.save() { dismiss() }
        }
    }
}

// MARK: Move to project (`MoveToProjectMenuItems.tsx`)

struct MoveToProjectSheet: View {
    let chat: Chat
    let actions: ChatActionsModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        NavigationStack {
            List {
                Section {
                    projectRows
                }
                if chat.projectID != nil {
                    Section {
                        Button {
                            actions.move(chat, toProject: nil)
                        } label: {
                            Label(L10n.string("move.remove"), systemImage: "folder.badge.minus")
                        }
                        .disabled(isOffline)
                    }
                }
            }
            .navigationTitle(L10n.string("actions.move"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("common.cancel"), role: .cancel) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var projectRows: some View {
        if let projects = actions.projects(for: chat) {
            if projects.isEmpty {
                Text(L10n.string("move.empty")).foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(projects) { project in
                let isCurrent = project.id == chat.projectID
                Button {
                    if isCurrent { dismiss() } else { actions.move(chat, toProject: project.id) }
                } label: {
                    HStack {
                        Label {
                            Text(verbatim: project.name).lineLimit(1, atAccessibilitySizes: 2)
                                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                        } icon: {
                            ProjectIcon(name: project.name, icon: project.icon, size: CoderMetrics.listTileSize)
                        }
                        .foregroundStyle(CoderColor.contentPrimary)
                        Spacer()
                        if isCurrent {
                            Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink)
                        }
                    }
                }
                .disabled(isOffline)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        } else if let error = actions.projectsState.error {
            Text(verbatim: errorMessage(error, fallback: L10n.string("move.failed")))
                .foregroundStyle(CoderColor.contentSecondary)
        } else {
            Text(L10n.string("move.loading")).foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

// MARK: Archive and delete confirmation (`ArchiveAndDeleteWorkspaceDialog.tsx`)

struct ArchiveAndDeleteSheet: View {
    let confirmation: ChatActionsModel.DeleteConfirmation
    let actions: ChatActionsModel
    @State private var typedName = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOffline) private var isOffline

    private var name: String { confirmation.workspace.deletionName(viewerID: actions.currentUserID) }
    private var canDelete: Bool { typedName == name }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L10n.string("delete.description"))
                    Label {
                        Text(L10n.string("delete.warning"))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(CoderColor.warning)
                    }
                }
                Section {
                    TextField(L10n.string("delete.field"), text: $typedName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(confirm)
                } header: {
                    Text(L10n.format("delete.typeToConfirm", name))
                        .textCase(nil)
                }
            }
            .navigationTitle(L10n.string("delete.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The inline title truncates between Cancel and Delete.
                ToolbarItem(placement: .principal) {
                    Text(L10n.string("delete.title"))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("common.cancel"), role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("delete.confirm"), role: .destructive, action: confirm)
                        .disabled(!canDelete || isOffline)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func confirm() {
        guard !isOffline, canDelete else { return }
        actions.confirmArchiveAndDelete(confirmation)
    }
}
