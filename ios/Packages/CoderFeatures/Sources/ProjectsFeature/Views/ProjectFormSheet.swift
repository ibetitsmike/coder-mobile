import CoderModels
import DesignKit
import SwiftUI

/// "Create a project" and "Edit project" (docs/06 section 7.4).
public struct ProjectFormSheet: View {
    @Bindable var model: ProjectFormModel
    let onSaved: (ChatProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focused: ProjectFormModel.Field?
    @State private var showsPicker = false
    @State private var showsDiscard = false
    /// Made on first open, so the form does not read the picker data.
    @State private var picker: EmojiPickerModel?

    public init(model: ProjectFormModel, onSaved: @escaping (ChatProject) -> Void) {
        self.model = model
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(model.nameLabel, text: $model.name)
                        .focused($focused, equals: .name)
                        .submitLabel(.next)
                } header: {
                    Text(model.nameLabel)
                } footer: {
                    fieldFooter(.name)
                }
                Section {
                    TextField(L10n.string("form.description"), text: $model.description, axis: .vertical)
                        .lineLimit(3, reservesSpace: true)
                        .focused($focused, equals: .description)
                } header: {
                    Text(L10n.string("form.description"))
                } footer: {
                    fieldFooter(.description)
                }
                if model.isCreate {
                    Section {
                        Picker(selection: $model.organizationID) {
                            ForEach((model.selectedOrganization == nil ? [model.organizationID] : []) + model.organizations.map(\.id), id: \.self) { id in
                                Text(verbatim: {
                                    if let organization = model.organizations.first(where: { $0.id == id }) {
                                        return ProjectsListModel.displayName(organization)
                                    }
                                    return L10n.string("form.organization.placeholder")
                                }()).tag(id)
                            }
                        } label: {
                            Text(L10n.string("form.organization"))
                        }
                        .pickerStyle(.menu)
                        .disabled(model.isSaving || model.organizations.isEmpty)
                    } footer: {
                        if let error = model.error(for: .organizationID) {
                            Text(verbatim: error).foregroundStyle(CoderColor.destructive)
                        } else if let help = model.organizationHelp {
                            Text(verbatim: help)
                        }
                    }
                }
                Section {
                    // At accessibility sizes the field gets the row's width and
                    // the icon and Emoji go under it: beside them the path kept
                    // a few letters and the button broke into "Em", "oji".
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
                        : AnyLayout(HStackLayout(spacing: CoderMetrics.space8))
                    layout {
                        TextField(L10n.string("form.icon"), text: $model.icon, prompt: Text(L10n.string("form.icon.placeholder")))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .icon)
                        HStack(spacing: CoderMetrics.space8) {
                            ProjectIcon(name: model.name, icon: model.icon, size: 28)
                                .accessibilityHidden(true)
                            Button(L10n.string("form.icon.pick")) {
                                focused = nil
                                if picker == nil { picker = EmojiPickerModel() }
                                showsPicker = true
                            }
                            .buttonStyle(.bordered)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel(L10n.string("form.icon.pick.accessibility"))
                            .iconPicker(isPresented: $showsPicker, model: picker) { value in
                                model.pickIcon(value)
                                showsPicker = false
                            }
                        }
                    }
                } header: {
                    Text(L10n.string("form.icon"))
                } footer: {
                    fieldFooter(.icon)
                }
                if let alert = model.alertError {
                    Section {
                        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                            Text(verbatim: alert.message).foregroundStyle(CoderColor.destructive)
                            if let detail = alert.detail {
                                Text(verbatim: detail).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                    }
                }
            }
            .disabled(model.isSaving)
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("dialog.cancel")) {
                        if model.isDirty { showsDiscard = true } else { dismiss() }
                    }
                    .disabled(model.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            if let project = await model.submit() { onSaved(project) }
                        }
                    } label: {
                        if model.isSaving { ProgressView() } else { Text(model.submitLabel) }
                    }
                    .disabled(!model.canSave)
                }
            }
            .onChange(of: focused) { old, _ in
                if let old { model.touch(old) }
            }
            .onChange(of: model.isDone) { _, isDone in if isDone { dismiss() } }
            .onAppear { focused = .name }
        }
        .interactiveDismissDisabled(model.isSaving || model.isDirty) { if !model.isSaving { showsDiscard = true } }
        .confirmationDialog(L10n.string("instructions.discard.title"), isPresented: $showsDiscard, titleVisibility: .visible) {
            Button(L10n.string("instructions.discard"), role: .destructive, action: model.discard)
            Button(L10n.string("instructions.keep"), role: .cancel) {}
        }
    }

    @ViewBuilder private func fieldFooter(_ field: ProjectFormModel.Field) -> some View {
        if let error = model.error(for: field) {
            Text(verbatim: error).foregroundStyle(CoderColor.destructive)
        } else if let counter = model.lengthCounter(for: field) {
            Text(verbatim: counter)
        }
    }
}
