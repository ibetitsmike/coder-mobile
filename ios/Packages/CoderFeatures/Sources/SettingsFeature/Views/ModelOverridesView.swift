import CoderModels
import DesignKit
import SwiftUI

/// The "Agents" section (docs/06 section 9.2).
struct ModelOverridesView: View {
    @Bindable var model: ModelOverridesModel

    var body: some View {
        List {
            Section {
                if model.showsOrganizationPicker, let selected = model.selectedOrganization {
                    organizationPicker(selected)
                }
            } footer: {
                Text(L10n.string("agents.description"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if model.overridesError != nil || !pageNotices.isEmpty {
                Section {
                    if let error = model.overridesError {
                        SettingsLoadErrorView(error: error, onRetry: model.retryOverrides)
                            .disabled(model.isRetryingOverrides)
                            .surfaceListRow()
                    }
                    ForEach(pageNotices, id: \.self) { notice in
                        SettingsNotice(text: notice, style: .info).surfaceListRow()
                    }
                }
            }
            ForEach(ModelOverridesModel.contexts, id: \.self) { context in
                ModelOverrideSection(model: model, context: context)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("section.agents"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.selectedOrganization?.id) { model.start() }
        .overlay(alignment: .top) { CoderToastOverlay(toast: $model.toast) }
    }

    private var pageNotices: [String] {
        var notices: [String] = []
        if !model.overridesEnabled { notices.append(L10n.string("agents.notice.disabled")) }
        if model.showsNoOrganizationNotice { notices.append(L10n.string("agents.notice.noOrganization")) }
        if model.showsNoModelsNotice { notices.append(L10n.string("agents.notice.noModels")) }
        return notices
    }

    private func organizationPicker(_ selected: Organization) -> some View {
        let optionTitle = { (id: String) -> String in
            guard let organization = model.organizations.first(where: { $0.id == id }) else { return "" }
            return model.label(organization)
        }
        return Picker(
            selection: Binding(get: { selected.id }, set: model.selectOrganization)
        ) {
            ForEach(model.organizations.map(\.id), id: \.self) { id in
                Text(verbatim: optionTitle(id)).tag(id)
            }
        } label: {
            Text(L10n.string("agents.organization"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .pickerStyle(.menu)
        .surfaceListRow()
    }
}

/// One override: the model menu, its effort, the row's notices and Save
/// (`PersonalModelOverrideRow.tsx:257-345`).
private struct ModelOverrideSection: View {
    let model: ModelOverridesModel
    let context: ModelOverridesModel.Context

    private var title: String { ModelOverridesModel.title(context) }

    var body: some View {
        // The web's order: title and description, the menu, the notices,
        // then Save on its own at the trailing edge.
        Section {
            modelMenu
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(title).padding(.horizontal, -16)
                Text(ModelOverridesModel.description(context))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .textCase(nil)
            }
        } footer: {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                if model.showsLoadingModels(context) {
                    Text(L10n.string("agents.loadingModels"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                if model.showsUnavailableSavedModel(context) {
                    SettingsNotice(text: L10n.string("agents.notice.unavailableSaved"), style: .warning)
                }
                if model.showsInvalidRootDeploymentDefault(context) {
                    SettingsNotice(text: L10n.string("agents.notice.invalidRoot"), style: .warning)
                }
                if model.modelsError != nil {
                    Text(L10n.string("agents.modelsFailed"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.destructive)
                }
                HStack {
                    Spacer()
                    Button(L10n.string("agents.save")) {
                        Task { await model.save(context) }
                    }
                    .primaryActionStyle()
                    .controlSize(.small)
                    .disabled(!model.canSave(context))
                }
            }
        }
    }

    private var modelMenu: some View {
        let efforts = model.reasoningEfforts(context)
        let effort = model.reasoningEffort(context).flatMap { efforts.contains($0) ? formatReasoningEffort($0) : nil }
        let name = model.selectedOption(context)?.displayName ?? model.placeholder(context)
        let value = effort.map { L10n.format("agents.modelEffort", name, $0) } ?? name
        return ModelPicker(
            options: model.modelOptions,
            fixedOptions: model.defaultOptions(context),
            selectedID: model.selection(context),
            efforts: efforts,
            reasoningEffort: model.reasoningEffort(context),
            isDisabled: model.isDisabled(context),
            onSelect: { model.select(context, $0) },
            onSelectEffort: { model.selectEffort(context, $0) }
        ) {
            HStack(spacing: CoderMetrics.space8) {
                SeparatedText(value)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(2, atAccessibilitySizes: nil)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .environment(\.agentPreferences, nil)
        .accessibilityLabel(L10n.format("agents.behavior", title))
        .accessibilityValue(effort.map { L10n.format("agents.accessibility.effort", name, $0) } ?? name)
        .surfaceListRow()
    }
}

/// An inline info or warning alert.
struct SettingsNotice: View {
    enum Style { case info, warning }

    let text: String
    let style: Style

    var body: some View {
        Label {
            Text(text)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: style == .warning ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(style == .warning ? CoderColor.warning : CoderColor.contentSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
