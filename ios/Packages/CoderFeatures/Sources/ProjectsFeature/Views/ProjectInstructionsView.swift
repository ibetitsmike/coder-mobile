import CoderModels
import DesignKit
import SwiftUI

/// The instructions editor (docs/06 section 7.6), pushed from the project page.
struct ProjectInstructionsView: View {
    @Bindable var model: ProjectInstructionsModel
    let onDone: () -> Void
    @State private var confirmsDelete = false
    @State private var showsDiscard = false
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                Text(L10n.string("instructions.description"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            Section {
                TextField(L10n.string("instructions.placeholder"), text: $model.draft, axis: .vertical)
                    .lineLimit(6...)
                    .focused($focused)
                    .disabled(model.isBusy)
                    .accessibilityLabel(L10n.string("setup.instructions"))
            }
            if model.hasConflict {
                Section {
                    VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                        Label(L10n.string("instructions.conflict"), systemImage: "exclamationmark.triangle.fill")
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.warning)
                        HStack(spacing: CoderMetrics.space8) {
                            Button(L10n.string("instructions.keepDraft"), action: model.keepDraft)
                                .buttonStyle(.bordered)
                            Button(L10n.string("instructions.loadLatest"), action: model.loadLatest)
                                .primaryActionStyle(controlSize: .regular)
                        }
                        .disabled(model.isBusy)
                    }
                }
            }
            if model.invisibleCharacterCount > 0 {
                Section {
                    Label(invisibleWarning, systemImage: "exclamationmark.triangle")
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.warning)
                }
            }
            if let error = model.errorText {
                Section {
                    VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                        Text(verbatim: error.title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.destructive)
                        if let detail = error.detail {
                            Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
            }
            if model.isEditing {
                Section {
                    Button(role: .destructive) { confirmsDelete = true } label: {
                        HStack {
                            Text(L10n.string("instructions.delete"))
                            if model.isDeleting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!model.canDelete)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.isBusy || model.asksBeforeLeaving)
        .toolbar {
            if model.asksBeforeLeaving {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: leave) {
                        Label(L10n.string("instructions.back"), systemImage: "chevron.backward")
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { if await model.save() { onDone() } }
                } label: {
                    if model.isSaving { ProgressView() } else { Text(L10n.string("form.save")) }
                }
                .disabled(!model.canSave)
            }
        }
        .confirmationDialog(L10n.string("instructions.delete.title"), isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button(L10n.string("instructions.delete.confirm"), role: .destructive) {
                Task { if await model.delete() { onDone() } }
            }
            Button(L10n.string("dialog.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.string("instructions.delete.message"))
        }
        .confirmationDialog(L10n.string("instructions.discard.title"), isPresented: $showsDiscard, titleVisibility: .visible) {
            Button(L10n.string("instructions.discard"), role: .destructive, action: onDone)
            Button(L10n.string("instructions.keep"), role: .cancel) {}
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, leave)
        .onChange(of: model.hasConflict) { _, conflict in
            // The confirmation would hide the conflict warning.
            if conflict { confirmsDelete = false }
        }
        .onAppear { focused = true }
    }

    private func leave() {
        guard !model.isBusy else { return }
        if model.asksBeforeLeaving { showsDiscard = true } else { onDone() }
    }

    /// `InvisibleCharactersAlert.tsx`.
    private var invisibleWarning: String {
        let count = model.invisibleCharacterCount
        return count == 1 ? L10n.string("instructions.invisible.one") : L10n.format("instructions.invisible.many", count)
    }
}

/// Read-only instructions for members who cannot edit, unclamped.
struct ProjectInstructionsReadView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CoderMetrics.listMargin)
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("setup.instructions"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The type-to-confirm delete dialog (docs/06 section 7.8, `DeleteDialog.tsx`),
/// from the project page and the project list.
struct DeleteProjectSheet: View {
    let projectName: String
    /// Read in `body`, so the sheet follows the model's observable state.
    let isDeleting: @MainActor () -> Bool
    let delete: @MainActor () async -> Bool
    let onFinish: (_ deleted: Bool) -> Void
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L10n.string("delete.irreversible")).coderTextStyle(.rowTitle)
                    Text(L10n.string("delete.warning"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                Section {
                    TextField(L10n.string("delete.field"), text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .accessibilityLabel(L10n.string("delete.field"))
                } header: {
                    Text(L10n.format("delete.typeToConfirm", projectName))
                        .textCase(nil)
                }
            }
            .disabled(isDeleting())
            .navigationTitle(L10n.string("delete.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("dialog.cancel")) { onFinish(false) }
                        .disabled(isDeleting())
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        Task {
                            let deleted = await delete()
                            onFinish(deleted)
                        }
                    } label: {
                        if isDeleting() { ProgressView() } else { Text(L10n.string("delete.confirm")) }
                    }
                    .disabled(typed != projectName || isDeleting())
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isDeleting())
    }
}
