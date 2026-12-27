import CoderModels
import DesignKit
import SwiftUI

/// `WorkspaceDeleteDialog.tsx`: type the name to delete one workspace, with
/// its owner's when it is not the viewer's.
struct WorkspaceDeleteSheet: View {
    let prompt: WorkspaceDeletePrompt
    let actions: WorkspaceActionsModel
    @State private var typedName = ""
    @State private var orphan = false
    /// Return was pressed on a wrong name (`DeleteConfirmationField.tsx`).
    @State private var submittedInvalid = false
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isOffline) private var isOffline

    private static let docsURL = URL(string: "https://coder.com/docs/workspaces/workspace-management#workspace-resources")!

    private var workspace: Workspace { prompt.workspace }
    private var name: String { workspace.deletionName(viewerID: actions.currentUserID) }
    private var isConfirmed: Bool { typedName == name }
    private var showsMismatch: Bool { !isConfirmed && !typedName.isEmpty && (!isFocused || submittedInvalid) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summary.surfaceListRow()
                    Text(L10n.string("delete.irreversible"))
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .surfaceListRow()
                }
                Section {
                    TextField(L10n.string("delete.field"), text: $typedName, prompt: Text(verbatim: name))
                        .coderTextStyle(.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .submitLabel(.done)
                        .focused($isFocused)
                        .onChange(of: typedName) { submittedInvalid = false }
                        .onSubmit {
                            submittedInvalid = !isConfirmed
                            if submittedInvalid { isFocused = true }
                            confirm()
                        }
                        .surfaceListRow()
                } header: {
                    Text(L10n.format("delete.typeToConfirm", name))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .textCase(nil)
                } footer: {
                    if showsMismatch {
                        Text(L10n.format("delete.mismatch", typedName))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.destructive)
                    }
                }
                if actions.canOrphan(workspace) { orphanSection }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("delete.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("dialog.cancel"), role: .cancel) { actions.deletePrompt = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("delete.confirm"), role: .destructive, action: confirm)
                        .tint(CoderColor.destructive)
                        .disabled(!isConfirmed || isOffline)
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .onAppear { isFocused = true }
        .task { await actions.observeDeletePermissions(workspace) }
    }

    private var summary: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        return layout {
            Text(verbatim: name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.format("delete.created", RelativeTime.fromNow(workspace.createdAt.date, now: .now)))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var orphanSection: some View {
        Section {
            Toggle(isOn: $orphan) {
                Text(L10n.string("delete.orphan"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.warning)
            }
            .toggleStyle(.coderSwitch)
            .surfaceListRow()
        } footer: {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                Text(L10n.string("delete.orphan.detail"))
                    .foregroundStyle(CoderColor.contentSecondary)
                Link(L10n.string("delete.orphan.docs"), destination: Self.docsURL)
                    .foregroundStyle(CoderColor.contentLink)
            }
            .coderTextStyle(.callout)
        }
    }

    private func confirm() {
        guard !isOffline else { return }
        actions.confirmDelete(prompt, typedName: typedName, orphan: orphan)
    }
}
