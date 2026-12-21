#if os(iOS)
import CoderModels
import DesignKit
import SwiftUI
import UniformTypeIdentifiers

/// The skill editor as a sheet: the web's editor dialog fields in a `Form`
/// (`SkillEditor.tsx`).
public struct SkillEditorView: View {
    @Bindable var model: SkillEditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var importsFile = false
    @State private var confirmsDiscard = false

    public init(model: SkillEditorModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            content
                .scrollContentBackground(.hidden)
                .background(CoderColor.surfacePrimary)
                .navigationTitle(model.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled(model.isDirty || model.isSubmitting)
        .task { await model.load() }
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            model.importFile(Self.read(result))
        }
        .confirmationDialog(L10n.string("discard.title"), isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(L10n.string("discard.confirm"), role: .destructive) { dismiss() }
            Button(L10n.string("discard.keep"), role: .cancel) {}
        } message: {
            Text(L10n.string("discard.message"))
        }
    }

    @ViewBuilder private var content: some View {
        if model.opened == nil {
            VStack(spacing: CoderMetrics.space12) {
                if let error = model.loadError {
                    Text(verbatim: error.message).coderTextStyle(.rowTitle)
                    if let detail = error.detail {
                        Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                    }
                    Button(L10n.string("list.retry")) { Task { await model.load() } }
                        .buttonStyle(.bordered)
                        .disabled(model.isLoading)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            form
        }
    }

    private var form: some View {
        Form {
            Section {
                Text(inlineCode(model.subtitle))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            if let error = model.submitError {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: error.message).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.destructive)
                        if let detail = error.detail {
                            Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
            }
            if !model.isReadOnly { importSection }
            Section {
                // A name that cannot change wraps at accessibility sizes,
                // where one line read "incident-run…".
                TextField(
                    L10n.string("editor.name.placeholder"), text: field(\.name, .name),
                    axis: !model.isCreate && dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(CoderTextStyle.code.font)
                    .disabled(!model.isCreate)
            } header: {
                SectionLabel(L10n.string("editor.name")).padding(.horizontal, -16)
            } footer: {
                footer(model.error(for: .name), hint: model.nameHint)
            }
            Section {
                TextField(L10n.string("editor.description.placeholder"), text: field(\.description, .description), axis: .vertical)
                    .lineLimit(1...4)
                    .disabled(model.isReadOnly)
            } header: {
                SectionLabel(L10n.string("editor.description")).padding(.horizontal, -16)
            } footer: {
                footer(model.error(for: .description), hint: nil)
            }
            if model.showsProjectSettings {
                projectSettings
            } else {
                Section {
                    Toggle(L10n.string("editor.invocable"), isOn: boolBinding(\.modelInvocable))
                        .toggleStyle(.coderSwitch)
                        .disabled(model.isReadOnly)
                } footer: {
                    Text(L10n.string("editor.invocable.help"))
                }
            }
            Section {
                TextEditor(text: field(\.body, .body))
                    .font(CoderTextStyle.code.font)
                    .frame(minHeight: 200)
                    .disabled(model.isReadOnly)
                    .overlay(alignment: .topLeading) {
                        if model.values.body.isEmpty {
                            Text(model.bodyPlaceholder)
                                .font(CoderTextStyle.code.font)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            } header: {
                SectionLabel(L10n.string("editor.body")).padding(.horizontal, -16)
            } footer: {
                footer(model.error(for: .body), hint: model.isReadOnly ? nil : model.sizeMeter)
            }
        }
    }

    private var importSection: some View {
        Section {
            TextEditor(text: $model.importText)
                .font(CoderTextStyle.code.font)
                .frame(minHeight: 88)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .overlay(alignment: .topLeading) {
                    if model.importText.isEmpty {
                        Text(verbatim: "---\nname: my-skill\ndescription: ...\n---\n\nBody...")
                            .font(CoderTextStyle.code.font)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: CoderMetrics.space12) {
                Button {
                    importsFile = true
                } label: {
                    Label(L10n.string("editor.import.upload"), systemImage: "square.and.arrow.up")
                }
                Spacer()
                if !model.importText.isEmpty {
                    Button(L10n.string("editor.import.clear")) { model.importText = "" }
                }
                Button(L10n.string("editor.import.action"), action: model.importMarkdown)
                    .disabled(model.importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .buttonStyle(.borderless)
            if let status = model.importStatus {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: status.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(status.isError ? CoderColor.destructive : CoderColor.success)
                    Text(verbatim: status.detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                }
            }
        } header: {
            SectionLabel(L10n.string("editor.import")).padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("editor.import.help"))
        }
    }

    @ViewBuilder private var projectSettings: some View {
        Section {
            Toggle(isOn: boolBinding(\.action)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("editor.action"))
                    Text(L10n.string("editor.action.help")).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .toggleStyle(.coderSwitch)
            .disabled(model.isReadOnly)
            if model.values.action == true {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("editor.displayName")).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                    TextField(
                        model.values.name.trimmingCharacters(in: .whitespaces).isEmpty
                            ? L10n.string("editor.displayName.placeholder") : model.values.name.trimmingCharacters(in: .whitespaces),
                        text: Binding(
                            get: { model.values.displayName ?? "" },
                            set: { model.values.displayName = $0; model.touch(.displayName) }
                        )
                    )
                    .disabled(model.isReadOnly)
                    Text(model.error(for: .displayName) ?? L10n.string("editor.displayName.help"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(model.error(for: .displayName) == nil ? CoderColor.contentSecondary : CoderColor.destructive)
                }
            }
            Toggle(isOn: boolBinding(\.modelInvocable)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("editor.invocable"))
                    Text(L10n.string("editor.invocable.help")).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .toggleStyle(.coderSwitch)
            .disabled(model.isReadOnly)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.string(model.isReadOnly ? "editor.close" : "editor.cancel")) {
                if model.isDirty { confirmsDiscard = true } else { dismiss() }
            }
            .disabled(model.isSubmitting)
        }
        if !model.isReadOnly {
            ToolbarItem(placement: .confirmationAction) {
                if model.isSubmitting {
                    ProgressView()
                } else {
                    Button(model.submitLabel) {
                        Task { if await model.submit() { dismiss() } }
                    }
                    .disabled(!model.canSubmit)
                }
            }
        }
    }

    private func footer(_ error: String?, hint: String?) -> some View {
        Group {
            if let error {
                Text(verbatim: error).foregroundStyle(CoderColor.destructive)
            } else if let hint {
                Text(verbatim: hint)
            }
        }
    }

    private func field(_ keyPath: WritableKeyPath<SkillFormValues, String>, _ field: SkillEditorModel.Field) -> Binding<String> {
        Binding(
            get: { model.values[keyPath: keyPath] },
            set: { value in
                model.values[keyPath: keyPath] = value
                model.touch(field)
            }
        )
    }

    private func boolBinding(_ keyPath: WritableKeyPath<SkillFormValues, Bool?>) -> Binding<Bool> {
        Binding(get: { model.values[keyPath: keyPath] ?? false }, set: { model.values[keyPath: keyPath] = $0 })
    }

    private static func read(_ result: Result<URL, any Error>) -> Data? {
        guard case .success(let url) = result else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? Data(contentsOf: url)
    }
}
#endif
