import CoderModels
import DesignKit
import SwiftUI

/// "Parameters" (`WorkspaceParametersPageView.tsx`): a form for a user who
/// may update the workspace (DECISIONS P33), else each parameter's label,
/// badges and value as the latest build set it, with a link to the
/// dashboard (P26).
struct WorkspaceParametersScreen: View {
    let model: WorkspaceParametersModel
    let isSheet: Bool
    let onScreenAppear: () -> Void
    let onScreenDisappear: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isOffline) private var isOffline
    /// Masked fields showing their value. Cleared when the app leaves the
    /// foreground, so the app switcher's snapshot never holds one.
    @State private var revealed: Set<String> = []
    @State private var showsDiscard = false

    var body: some View {
        List {
            switch model.phase {
            case .loading:
                Section {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            case .failed:
                Section {
                    loadError.listRowBackground(Color.clear)
                }
            case .loaded where model.form.rows.isEmpty:
                Section {
                    Text(L10n.string("parameters.empty"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                }
                if !model.isForm { editSection }
            case .loaded:
                let rows = model.form.rows
                if let note = model.versionNote {
                    // A header, so it starts where the parameters' intro does.
                    Section {
                        EmptyView()
                    } header: {
                        Text(verbatim: note)
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .textCase(nil)
                            .padding(.horizontal, -16)
                    }
                }
                if model.isBlocked {
                    Section {
                        ParameterUpdateBlockedBox().cardListRow()
                    }
                }
                if let error = model.formErrorText {
                    Section {
                        ErrorAlertBox(message: error.title, detail: error.detail, showsWorkspacesLink: false)
                            .cardListRow()
                    }
                }
                // A section each, so the cards keep the sections' spacing.
                ForEach(Array(model.form.diagnostics.enumerated()), id: \.offset) { _, diagnostic in
                    Section {
                        ParameterDiagnosticBox(diagnostic: diagnostic).cardListRow()
                    }
                }
                Section {
                    ForEach(rows) { row in
                        if model.isForm {
                            WorkspaceParameterFieldView(row: row, form: model.form, revealed: $revealed).surfaceListRow()
                        } else {
                            WorkspaceParameterRowView(row: row).surfaceListRow()
                        }
                    }
                } header: {
                    Text(L10n.string("parameters.header"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .textCase(nil)
                        .padding(.horizontal, -16)
                        .padding(.bottom, CoderMetrics.space4)
                } footer: {
                    badgeHelp(rows)
                }
                if model.isForm { submitSection }
                if model.needsDashboard { editSection }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("parameters.screenTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                if model.isForm {
                    // `Cancel` (`WorkspaceParametersPageView.tsx:293-295`).
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { leave() }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { dismiss() }
                    }
                }
            } else if model.asksBeforeLeaving {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: leave) {
                        Label(L10n.string("parameters.back"), systemImage: "chevron.backward")
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(model.asksBeforeLeaving)
        .interactiveDismissDisabled(model.asksBeforeLeaving)
        .confirmationDialog(
            L10n.string("parameters.discard.title"), isPresented: $showsDiscard, titleVisibility: .visible
        ) {
            Button(L10n.string("parameters.discard"), role: .destructive) { dismiss() }
            Button(L10n.string("parameters.keep"), role: .cancel) {}
        }
        .onAppear {
            model.load()
            onScreenAppear()
        }
        .onDisappear(perform: onScreenDisappear)
        .onChange(of: model.finished) { _, finished in
            if finished { dismiss() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { revealed = [] }
        }
    }

    private func leave() {
        if model.asksBeforeLeaving { showsDiscard = true } else { dismiss() }
    }

    private var submitSection: some View {
        Section {
            Button(action: model.submit) {
                HStack(spacing: CoderMetrics.space8) {
                    if model.submission != nil || model.isEvaluatingSubmit {
                        ProgressView().tint(CoderColor.contentInvert)
                    }
                    Text(verbatim: model.submitLabel)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(DetailActionStyle(prominent: true, horizontalPadding: CoderMetrics.space16))
            .disabled(!model.canSubmit || isOffline)
            // The web's `ConfirmDialog` is a modal; an alert keeps the
            // text readable at large sizes, where a popover hyphenates it.
            .alert(
                L10n.string("parameters.confirmRestart.title"),
                isPresented: Binding(get: { model.confirmingRestart }, set: { if !$0 { model.cancelRestart() } })
            ) {
                Button(role: .cancel, action: model.cancelRestart)
                Button(L10n.string("parameters.confirmRestart.confirm"), action: model.confirmRestart)
            } message: {
                Text(L10n.string("parameters.confirmRestart.message"))
            }
        } footer: {
            if model.form.isSlow && model.submission == nil && !model.isEvaluatingSubmit {
                HStack(spacing: CoderMetrics.space8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.string("parameters.evaluating"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private var loadError: some View {
        VStack(spacing: CoderMetrics.space12) {
            if let text = model.errorText {
                VStack(spacing: CoderMetrics.space4) {
                    Text(verbatim: text.title)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if let detail = text.detail {
                        Text(verbatim: detail)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .multilineTextAlignment(.center)
            }
            Button(L10n.string("error.retry"), action: model.retry)
                .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
        }
        .frame(maxWidth: .infinity)
    }

    /// The web explains each badge in a tooltip; a phone has no hover, so
    /// the explanations sit under the list for the badges it shows.
    @ViewBuilder
    private func badgeHelp(_ rows: [ParameterForm.Row]) -> some View {
        let help = [
            rows.contains(where: \.immutable)
                ? (L10n.string("parameters.immutable"), CoderColor.warning, L10n.string("parameters.immutable.help")) : nil,
            rows.contains(where: \.ephemeral)
                ? (L10n.string("parameters.ephemeral"), CoderColor.contentLink, L10n.string("parameters.ephemeral.help")) : nil,
        ].compactMap(\.self)
        if !help.isEmpty {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                ForEach(help, id: \.0) { badge, color, text in
                    Text("\(Text(verbatim: badge).bold().foregroundStyle(color)): \(Text(verbatim: text))")
                }
            }
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .padding(.horizontal, -16)
        }
    }

    private var editSection: some View {
        Section {
            if model.isForm {
                Text(L10n.string("parameters.dashboardOnly"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, CoderMetrics.space8)
            }
            Link(destination: model.dashboardURL) {
                Label(L10n.string("parameters.editInDashboard"), systemImage: "arrow.up.right.square")
                    .labelStyle(TrailingIconLabelStyle())
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

/// `DynamicParameter.tsx` `ParameterLabel` and the value it holds.
struct WorkspaceParameterRowView: View {
    let row: ParameterForm.Row

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            FlowRow(spacing: CoderMetrics.space8) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(verbatim: row.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if row.required {
                        Text(verbatim: "*")
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.destructive)
                    }
                }
                if row.immutable { CapsuleBadge(L10n.string("parameters.immutable"), color: CoderColor.warning) }
                if row.ephemeral { CapsuleBadge(L10n.string("parameters.ephemeral"), color: CoderColor.contentLink) }
            }
            .accessibilityHidden(true)
            if !row.description.isEmpty {
                Text(verbatim: row.description)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            WorkspaceParameterValueText(row: row)
                .padding(.top, CoderMetrics.space4)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.accessibilityTitle)
        .accessibilityValue(row.accessibilityValue)
    }
}

/// A value as the read-only screen shows it: dots for a masked one.
struct WorkspaceParameterValueText: View {
    let row: ParameterForm.Row

    var body: some View {
        if row.masked {
            Text(verbatim: String(repeating: "\u{2022}", count: 8))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
        } else if row.value.isEmpty {
            Text(L10n.string("parameters.noValue"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        } else {
            Text(verbatim: row.value)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A form-wide diagnostic (`WorkspaceParametersPageView.tsx:199-220`).
struct ParameterDiagnosticBox: View {
    let diagnostic: FriendlyDiagnostic

    var body: some View {
        let color = diagnostic.severity == .error ? CoderColor.destructive : CoderColor.warning
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            Text(verbatim: diagnostic.summary).fontWeight(.medium)
            if !diagnostic.detail.isEmpty { Text(verbatim: diagnostic.detail) }
        }
        .coderTextStyle(.caption)
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CoderMetrics.space12)
        .cardChrome(fill: .clear, border: color.opacity(0.6))
        .accessibilityElement(children: .combine)
    }
}

/// "Workspace update blocked" (`WorkspaceParametersPageView.tsx:167-197`).
struct ParameterUpdateBlockedBox: View {
    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            Text(L10n.string("parameters.blocked.title"))
                .coderTextStyle(.callout)
                .fontWeight(.semibold)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(Self.markdown("parameters.blocked.cause"))
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                ForEach(["parameters.blocked.required", "parameters.blocked.options", "parameters.blocked.logic"], id: \.self) { key in
                    HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space8) {
                        Text(verbatim: "\u{2022}")
                        Text(Self.markdown(key))
                    }
                }
            }
            Text(Self.markdown("parameters.blocked.contact"))
            Text(Self.markdown("parameters.blocked.defaults"))
        }
        .coderTextStyle(.caption)
        .foregroundStyle(CoderColor.contentSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CoderMetrics.space12)
        .cardChrome(fill: .clear, border: CoderColor.destructive.opacity(0.6))
        .accessibilityElement(children: .combine)
    }

    /// The web's `<strong>` runs are bold in the primary color.
    private static func markdown(_ key: String) -> AttributedString {
        let markdown = L10n.string(key)
        guard var text = try? AttributedString(markdown: markdown) else { return AttributedString(markdown) }
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].foregroundColor = CoderColor.contentPrimary
        }
        return text
    }
}
