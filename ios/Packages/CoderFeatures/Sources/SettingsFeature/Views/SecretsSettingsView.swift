import CoderModels
import DesignKit
import SwiftUI

/// The saved-key field placeholder; never a returned value
/// (`AgentSettingsAPIKeysPageView.tsx:22`).
private let savedKeyPlaceholder = "••••••••••••••••"

/// "Secrets (API keys)" (docs/06 section 9.6), built once per push.
struct SecretsSettingsScreen: View {
    @State private var model: SecretsSettingsModel

    init(settings: AgentSettingsModel) {
        _model = State(initialValue: SecretsSettingsModel(cache: settings.cache, service: settings.service))
    }

    var body: some View { SecretsSettingsView(model: model) }
}

struct SecretsSettingsView: View {
    @Bindable var model: SecretsSettingsModel
    @State private var removeTarget: UserAIProviderKeyConfig?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Half a one-line model chip's height.
    @ScaledMetric(relativeTo: .caption) private var chipRadius: CGFloat = 11

    var body: some View {
        List {
            Section {
                Text(L10n.string("secrets.description"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .listRowBackground(Color.clear)
            }
            if let error = model.providersError {
                Section {
                    SettingsLoadErrorView(error: error, onRetry: model.retryProviders)
                        .listRowBackground(Color.clear)
                }
            } else if let providers = model.providers {
                if providers.isEmpty {
                    emptySection
                } else {
                    ForEach(providers, id: \.provider.id) { provider in
                        providerSection(provider)
                    }
                }
            } else {
                Section { ProgressView().surfaceListRow() }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("section.secrets"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.start()
            model.observeModelLists()
        }
        .onDisappear { model.stop() }
        // Model lists follow the organizations, which load separately.
        .onChange(of: model.organizationIDs) { _, _ in model.observeModelLists() }
        .overlay(alignment: .top) { CoderToastOverlay(toast: $model.toast) }
        .confirmationDialog(
            L10n.string("secrets.remove.title"),
            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
            titleVisibility: .visible,
            presenting: removeTarget
        ) { provider in
            Button(L10n.string("secrets.remove"), role: .destructive) {
                removeTarget = nil
                model.remove(provider)
            }
        } message: { provider in
            Text(model.removeMessage(provider))
        }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string("secrets.empty.title"))
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(L10n.string("secrets.empty.help"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear)
        }
    }

    private func providerSection(_ provider: UserAIProviderKeyConfig) -> some View {
        Section {
            statusRow(provider).surfaceListRow()
            keyRow(provider).surfaceListRow()
            actionsRow(provider).surfaceListRow(minHeight: 0)
            modelsRow(provider).surfaceListRow(minHeight: 0)
        } header: {
            SectionLabel(provider.panelTitle).padding(.horizontal, -16)
        }
    }

    private func statusRow(_ provider: UserAIProviderKeyConfig) -> some View {
        let status = model.status(provider)
        return VStack(alignment: .leading, spacing: 6) {
            Text(status.label)
                .coderTextStyle(.meta)
                .fontWeight(.medium)
                .foregroundStyle(status.foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(status.background))
            if let note = status.note {
                Text(note)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyRow(_ provider: UserAIProviderKeyConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("secrets.field.label"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            SecureField(
                provider.hasUserAPIKey && model.draft(provider).isEmpty
                    ? savedKeyPlaceholder
                    : L10n.string("secrets.field.placeholder"),
                text: Binding(get: { model.draft(provider) }, set: { model.setDraft(provider, $0) })
            )
            .coderTextStyle(.rowTitle, size: 15)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .disabled(!provider.byokEnabled || model.busy.contains(provider.provider.id))
        }
    }

    /// At accessibility sizes the buttons stack: side by side Remove broke
    /// into "Re-", "mov", "e" in a circle.
    private func actionsRow(_ provider: UserAIProviderKeyConfig) -> some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space12))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        return layout {
            Button(L10n.string("secrets.save")) { model.save(provider) }
                .primaryActionStyle(controlSize: .regular)
                .disabled(!model.canSave(provider))
            if provider.hasUserAPIKey {
                Button(L10n.string("secrets.remove")) { removeTarget = provider }
                    .destructiveActionStyle(controlSize: .regular)
                    .disabled(!model.canRemove(provider))
            }
            if model.busy.contains(provider.provider.id) {
                ProgressView()
            }
            if !stacks { Spacer(minLength: 0) }
        }
    }

    private func modelsRow(_ provider: UserAIProviderKeyConfig) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("secrets.models.title"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            modelsContent(provider)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func modelsContent(_ provider: UserAIProviderKeyConfig) -> some View {
        if model.isModelsLoading {
            ProgressView()
        } else {
            let enabled = model.enabledModels(provider)
            if enabled.isEmpty {
                Text(model.areModelsUnavailable
                    ? L10n.string("secrets.models.unavailable")
                    : L10n.string("secrets.models.none"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            } else {
                FlowRow(spacing: CoderMetrics.space8) {
                    ForEach(enabled) { chatModel in
                        Text(chatModel.displayName.isEmpty ? chatModel.model : chatModel.displayName)
                            .coderTextStyle(.caption, size: 13)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            // A capsule for one line; a name on several
                            // lines ran past a capsule's round ends.
                            .background(RoundedRectangle(cornerRadius: chipRadius, style: .continuous).fill(CoderColor.surfaceTertiary))
                    }
                }
            }
        }
    }
}

/// A status badge's colors by the web's badge variant
/// (`AgentSettingsAPIKeysPageView.tsx:30-61`).
extension SecretsSettingsModel.ProviderStatus {
    var foreground: Color {
        switch self {
        case .userKeysDisabled, .sharedKey: CoderColor.contentSecondary
        case .keySaved: CoderColor.success
        case .noKey: CoderColor.warning
        }
    }

    var background: Color {
        switch self {
        case .userKeysDisabled, .sharedKey: CoderColor.surfaceTertiary
        case .keySaved: CoderColor.surfaceGreen
        case .noKey: CoderColor.surfaceOrange
        }
    }
}

extension UserAIProviderKeyConfig {
    /// `display_name || provider` (`AgentSettingsAPIKeysPageView.tsx:126`).
    var panelTitle: String {
        provider.displayName.isEmpty ? provider.type.rawValue : provider.displayName
    }
}
