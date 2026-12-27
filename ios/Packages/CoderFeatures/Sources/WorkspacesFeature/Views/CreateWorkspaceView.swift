import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

/// Creating a workspace, as a sheet: the template picker
/// (`WorkspacesButton.tsx`), then the form (`CreateWorkspacePageView.tsx`).
public struct CreateWorkspaceView: View {
    let templates: WorkspaceTemplatesModel
    let organizationID: String?
    /// The new workspace, once the sheet has closed itself.
    let onCreated: (Workspace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var path: [CreateWorkspaceModel]

    /// With a `template` it opens on that template's form.
    public init(templates: WorkspaceTemplatesModel, template: Template? = nil, organizationID: String? = nil, onCreated: @escaping (Workspace) -> Void) {
        _path = State(initialValue: template.map { [templates.makeForm($0)] } ?? [])
        self.templates = templates
        self.organizationID = organizationID
        self.onCreated = onCreated
    }

    public var body: some View {
        NavigationStack(path: $path) {
            WorkspaceTemplatePicker(templates: templates, organizationID: organizationID) { path = [templates.makeForm($0)] }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() }
                    }
                }
                .navigationDestination(for: CreateWorkspaceModel.self) { model in
                    CreateWorkspaceForm(model: model, isOffline: templates.isOffline) { workspace in
                        dismiss()
                        onCreated(workspace)
                    }
                }
        }
        .interactiveDismissDisabled(!path.isEmpty)
        .presentationSizing(.page)
    }
}

/// The templates, searchable by either name, the most used first.
struct WorkspaceTemplatePicker: View {
    let templates: WorkspaceTemplatesModel
    let organizationID: String?
    let onSelect: (Template) -> Void

    @State private var query = ""

    var body: some View {
        List {
            if let all = templates.templates(in: organizationID) {
                let matches = all.filter { WorkspaceTemplatesModel.matches($0, query) }
                if matches.isEmpty {
                    Text(L10n.string(all.isEmpty ? "create.templates.empty" : "create.templates.noMatch"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .surfaceListRow()
                }
                ForEach(matches) { template in
                    Button { onSelect(template) } label: { row(template) }
                        .buttonStyle(.plain)
                        .surfaceListRow()
                }
            } else if templates.isOffline {
                CreateLoadError(title: L10n.string("create.offline"), detail: nil) { Task { await templates.refresh() } }
                    .listRowBackground(Color.clear)
            } else if let error = templates.error {
                CreateLoadError(
                    title: errorMessage(error, fallback: L10n.string("create.templates.failed")), detail: errorDetail(error)
                ) { Task { await templates.refresh() } }
                    .listRowBackground(Color.clear)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .searchable(
            text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("create.templates.search")
        )
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle(L10n.string("create.templates.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: templates.isOffline) { await templates.refresh() }
    }

    private func row(_ template: Template) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            ProjectIcon(name: template.title, icon: template.icon)
            VStack(alignment: .leading, spacing: 2) {
                FlowRow(spacing: CoderMetrics.space8) {
                    Text(verbatim: template.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if template.deprecated { CapsuleBadge(L10n.string("create.deprecated"), color: CoderColor.warning) }
                }
                Text(verbatim: WorkspaceTemplatesModel.developers(template))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct CreateWorkspaceForm: View {
    @Bindable var model: CreateWorkspaceModel
    let isOffline: Bool
    let onCreated: (Workspace) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// Masked fields showing their value, as in `WorkspaceParametersScreen`.
    @State private var revealed: Set<String> = []
    @FocusState private var nameFocused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            list(proxy)
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        List {
            if model.phase != .loaded, isOffline {
                CreateLoadError(title: L10n.string("create.offline"), detail: nil, retry: model.load)
                    .listRowBackground(Color.clear)
            } else {
                switch model.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                case .failed:
                    CreateLoadError(title: model.errorText?.title ?? "", detail: model.errorText?.detail, retry: model.load)
                        .listRowBackground(Color.clear)
                    dashboardSection
                case .loaded:
                    loaded(proxy)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("create.title"))
        .navigationBarTitleDisplayMode(.inline)
        // Going back while the server creates it would lose the result.
        .navigationBarBackButtonHidden(model.isCreating)
        .onAppear(perform: model.load)
        .onChange(of: isOffline) { if !isOffline { model.load() } }
        .onChange(of: model.created) { _, workspace in
            if let workspace { onCreated(workspace) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshExternalAuth() } } else { revealed = [] }
        }
    }

    @ViewBuilder
    private func loaded(_ proxy: ScrollViewProxy) -> some View {
        if let error = model.formErrorText {
            Section {
                ErrorAlertBox(message: error.title, detail: error.detail, showsWorkspacesLink: false).cardListRow()
            }
        }
        Section {
            HStack(spacing: CoderMetrics.space12) {
                ProjectIcon(name: model.template.title, icon: model.template.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.template.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if let description = model.template.description, !description.isEmpty {
                        Text(verbatim: description)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .surfaceListRow().id("create.top")
            nameField.surfaceListRow().id("create.name")
        } footer: {
            if model.template.useClassicParameterFlow == true {
                Text(L10n.string("create.classicParameters")).padding(.horizontal, -16)
            }
        }
        if !model.externalAuth.isEmpty { signInSection }
        ForEach(Array(model.form.diagnostics.enumerated()), id: \.offset) { _, diagnostic in
            Section {
                ParameterDiagnosticBox(diagnostic: diagnostic).cardListRow()
            }
        }
        if !model.presets.isEmpty { presetSection }
        let rows = model.rows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    WorkspaceParameterFieldView(row: row, form: model.form, revealed: $revealed)
                        .surfaceListRow().id("create.parameter.\(row.name)")
                }
            } header: {
                header("create.parameters", detail: "create.parameters.detail")
            }
        }
        Section {
            Button(action: model.submit) {
                HStack(spacing: CoderMetrics.space8) {
                    if model.isCreating { ProgressView().tint(CoderColor.contentInvert) }
                    Text(L10n.string(model.isCreating ? "create.submitting" : "create.submit"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(DetailActionStyle(prominent: true, horizontalPadding: CoderMetrics.space16))
            .disabled(isOffline || !model.canSubmit)
        } footer: {
            if isOffline {
                Text(L10n.string("offline.action"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if model.form.isSlow && !model.isCreating {
                HStack(spacing: CoderMetrics.space8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.string("parameters.evaluating"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .accessibilityElement(children: .combine)
            } else if let blocker = model.blocker, let text = model.blockerText {
                Button {
                    let id: String
                    switch blocker {
                    case .name, .invalidName: id = "create.name"
                    case .signIn(let authID, _): id = "create.signIn.\(authID)"
                    case .missingParameter(let name, _), .invalidParameter(let name, _): id = "create.parameter.\(name)"
                    case .form: id = "create.top"
                    }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                    if blocker == .name || blocker == .invalidName { nameFocused = true }
                } label: {
                    Text(verbatim: text)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentLink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                .buttonStyle(.plain)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        dashboardSection
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            Text(L10n.string("create.name"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            TextField(L10n.string("create.name"), text: Binding(
                get: { model.name }, set: { model.name = $0.trimmingCharacters(in: .whitespaces) }
            ), prompt: Text(verbatim: ""))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityLabel(L10n.string("create.name"))
                .modifier(ParameterFieldChrome(disabled: !model.canEdit))
                .disabled(!model.canEdit)
                .focused($nameFocused)
            if let error = model.nameError {
                Text(verbatim: error)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: model.useSuggestedName) {
                Text(verbatim: L10n.format("create.name.suggestion", model.suggestedName))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentLink)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.canEdit)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var signInSection: some View {
        Section {
            ForEach(model.externalAuth) { auth in
                StackingRow(fills: true, spacerMinLength: CoderMetrics.space8, stackedSpacing: CoderMetrics.space8) {
                    HStack(spacing: CoderMetrics.space8) {
                        ProjectIcon(name: auth.displayName, icon: auth.displayIcon)
                        FlowRow(spacing: CoderMetrics.space8) {
                            Text(verbatim: auth.displayName)
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.contentPrimary)
                            if !auth.authenticated, auth.optional != true {
                                CapsuleBadge(L10n.string("parameters.required"), color: CoderColor.warning)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                } trailing: {
                    signIn(auth)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                .surfaceListRow().id("create.signIn.\(auth.id)")
            }
        } header: {
            header("create.externalAuth", detail: "create.externalAuth.detail")
        }
    }

    @ViewBuilder
    private func signIn(_ auth: TemplateVersionExternalAuth) -> some View {
        if auth.authenticated {
            HStack(spacing: CoderMetrics.space4) {
                Image(systemName: "checkmark").accessibilityHidden(true)
                Text(L10n.string("create.externalAuth.done"))
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
        } else {
            let state = model.signIns[auth.id]
            HStack(spacing: CoderMetrics.space8) {
                if state == .waiting {
                    ProgressView().accessibilityLabel(L10n.string("create.externalAuth.waiting"))
                } else if state == .abandoned {
                    Button { model.waitForSignIn(auth.id) } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.format("create.externalAuth.check", auth.displayName))
                }
                // Stays on while waiting: the user may have closed the page.
                Button {
                    guard let url = URL(string: auth.authenticateURL) else { return }
                    openURL(url)
                    model.waitForSignIn(auth.id)
                } label: {
                    Label(L10n.string("create.externalAuth.signIn"), systemImage: "arrow.up.right.square")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .secondaryActionStyle()
                .controlSize(.regular)
                .accessibilityLabel(L10n.format("create.externalAuth.signInWith", auth.displayName))
                .disabled(!model.canEdit)
            }
        }
    }

    private var presetSection: some View {
        Section {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                Text(L10n.string("create.preset"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityHidden(true)
                Menu {
                    let presetSelection = Binding(
                        get: { model.selectedPresetID ?? "" },
                        set: { model.selectPreset($0.isEmpty ? nil : $0) }
                    )
                    // Separate inline pickers make SwiftUI draw the divider that Sections ignore.
                    Picker(L10n.string("create.preset"), selection: presetSelection) {
                        Text(L10n.string("create.preset.none")).tag("")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Picker(L10n.string("create.preset"), selection: presetSelection) {
                        ForEach(model.presets, id: \.id) { preset in
                            Text(verbatim: Self.title(preset)).tag(preset.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: CoderMetrics.space8) {
                        Text(verbatim: selectedPresetTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CoderColor.contentSecondary)
                            .accessibilityHidden(true)
                    }
                    .modifier(ParameterFieldChrome(disabled: false))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .menuOrder(.fixed)
                .disabled(!model.canEdit)
                .accessibilityLabel(L10n.string("create.preset"))
                .accessibilityValue(selectedPresetTitle)
                if let description = selectedPreset?.description, !description.isEmpty {
                    Text(verbatim: description)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.offersPresetParameters {
                    Toggle(isOn: $model.showsPresetParameters) {
                        Text(L10n.string("create.preset.show"))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentPrimary)
                    }
                    .toggleStyle(.coderSwitch)
                    .frame(minHeight: CoderMetrics.touchTarget)
                }
            }
            .surfaceListRow()
        }
    }

    private var selectedPreset: TemplateVersionPreset? { model.presets.first { $0.id == model.selectedPresetID } }
    private var selectedPresetTitle: String { selectedPreset.map(Self.title) ?? L10n.string("create.preset.none") }

    private static func title(_ preset: TemplateVersionPreset) -> String {
        preset.isDefault ? L10n.format("create.preset.default", preset.name) : preset.name
    }

    private var dashboardSection: some View {
        Section {
            Link(destination: model.dashboardURL) {
                Label(L10n.string("create.inDashboard"), systemImage: "arrow.up.right.square")
                    .labelStyle(TrailingIconLabelStyle())
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
        } footer: {
            Text(L10n.string(model.needsDashboard ? "create.inDashboard.control" : "create.inDashboard.detail"))
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func header(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.string(title))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.string(detail))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .textCase(nil)
        .padding(.horizontal, -16)
        .padding(.bottom, CoderMetrics.space4)
    }
}

private struct CreateLoadError: View {
    let title: String
    let detail: String?
    let retry: () -> Void

    var body: some View {
        VStack(spacing: CoderMetrics.space12) {
            VStack(spacing: CoderMetrics.space4) {
                Text(verbatim: title)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let detail {
                    Text(verbatim: detail)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .multilineTextAlignment(.center)
            Button(L10n.string("error.retry"), action: retry)
                .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
        }
        .frame(maxWidth: .infinity)
    }
}
