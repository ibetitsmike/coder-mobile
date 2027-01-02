import CoderModels
import DesignKit
import SwiftUI

/// Screen section 9.5, "Compaction" (`AgentSettingsCompactionPageView.tsx`),
/// also pushed from the context sheet's menu.
public struct CompactionSettingsScreen: View {
    @State private var model: CompactionSettingsModel

    public init(settings: AgentSettingsModel) {
        _model = State(initialValue: CompactionSettingsModel(cache: settings.cache, service: settings.service, drafts: settings.drafts))
    }

    public var body: some View {
        CompactionSettingsView(model: model)
    }
}

struct CompactionSettingsView: View {
    @Bindable var model: CompactionSettingsModel
    @State private var showsLeaveDialog = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Text(L10n.string("compaction.description"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .listRowBackground(Color.clear)
            }
            compactionSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(AgentSettingsSection.compaction.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.hasUnsavedDrafts)
        .toolbar {
            if model.hasUnsavedDrafts {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showsLeaveDialog = true
                    } label: {
                        Label(L10n.string("compaction.unsaved.title"), systemImage: "chevron.backward")
                    }
                }
            }
        }
        .confirmationDialog(
            L10n.string("compaction.unsaved.title"),
            isPresented: $showsLeaveDialog,
            titleVisibility: .visible
        ) {
            Button(L10n.string("compaction.unsaved.leave"), role: .destructive) {
                model.discardDrafts()
                dismiss()
            }
            Button(L10n.string("compaction.unsaved.stay"), role: .cancel) {}
        } message: {
            Text(L10n.string("compaction.unsaved.message"))
        }
        .onAppear {
            model.start()
            model.syncOrganizationQueries()
        }
        .onDisappear { model.stop() }
        .onChange(of: model.organizations?.map(\.id)) {
            model.syncOrganizationQueries()
        }
    }

    /// "Context compaction": the picker, then one row per enabled model
    /// (`UserCompactionThresholdSettings.tsx:686-763`).
    private var compactionSection: some View {
        let optionTitle = { (id: String) -> String in
            guard let organization = model.organizationOptions.first(where: { $0.id == id }) else { return "" }
            return AgentSettingsModel.displayName(organization)
        }
        return Section {
            if model.organizationOptions.count > 1, let active = model.activeOrganization {
                Picker(
                    selection: Binding(
                        get: { active.id },
                        set: { model.selectedOrganizationID = $0 }
                    )
                ) {
                    ForEach(model.organizationOptions.map(\.id), id: \.self) { id in
                        Text(verbatim: optionTitle(id)).tag(id)
                    }
                } label: {
                    Text(L10n.string("compaction.organization"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .pickerStyle(.menu)
            }
            if let error = model.thresholdsError {
                SettingsLoadErrorView(error: error, onRetry: model.retryThresholds)
                    .surfaceListRow()
            } else if model.modelsLoading || model.organizations == nil {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .surfaceListRow()
            } else if model.enabledModels.isEmpty {
                if let error = model.modelsError {
                    SettingsLoadErrorView(error: error, onRetry: model.retryModels)
                        .surfaceListRow()
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.string("compaction.empty.title"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        Text(L10n.string("compaction.empty.description"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                    .surfaceListRow()
                }
            } else {
                ForEach(model.visibleModels) { config in
                    CompactionModelRow(model: model, config: config)
                }
            }
        } header: {
            // The web's order: heading, help, then the table's column heads.
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                SectionLabel(L10n.string("compaction.contextSection.title")).padding(.horizontal, -16)
                Text(footerText)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .textCase(nil)
                if !model.visibleModels.isEmpty, model.thresholdsError == nil {
                    CompactionColumns(
                        model: Text(L10n.string("compaction.column.model")),
                        defaultValue: Text(L10n.string("compaction.column.default")),
                        threshold: Text(L10n.string("compaction.column.threshold")),
                        effective: Text(L10n.string("compaction.column.effective")),
                        isHeader: true
                    )
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .textCase(nil)
                    .padding(.top, CoderMetrics.space8)
                }
            }
        }
    }

    /// "Control when conversation context is automatically summarized for each
    /// model." plus the 100% sentence for this deployment
    /// (`ContextCompactionHeader`, `UserCompactionThresholdSettings.tsx:107-122`).
    private var footerText: String {
        let sentence = model.mayHaveOrganizationOverride
            ? L10n.string("compaction.header.100.override")
            : L10n.string("compaction.header.100")
        return "\(L10n.string("compaction.contextSection.help")) \(sentence)"
    }
}

/// The table's columns (`UserCompactionThresholdSettings.tsx:705-713`) at
/// fixed widths so the heads line up with every row. The web's Context
/// column folds under the model name to fit a phone. Accessibility sizes
/// leave no room for columns: each row labels its own values instead.
private struct CompactionColumns<Model: View, Default: View, Threshold: View, Effective: View>: View {
    let model: Model
    let defaultValue: Default
    let threshold: Threshold
    let effective: Effective
    var isHeader = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var defaultWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var thresholdWidth: CGFloat = 72
    @ScaledMetric(relativeTo: .caption) private var effectiveWidth: CGFloat = 56

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space8) {
                model.frame(maxWidth: .infinity, alignment: .leading)
                defaultValue.frame(width: defaultWidth, alignment: .trailing)
                threshold.frame(width: thresholdWidth, alignment: .trailing)
                effective.frame(width: effectiveWidth, alignment: .trailing)
            }
        } else if !isHeader {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                model
                labeled("compaction.column.default", defaultValue)
                labeled("compaction.column.threshold", threshold)
                labeled("compaction.column.effective", effective)
            }
        }
    }

    /// The label keeps its width: beside the flexible field it broke as
    /// "Threshol" over "d".
    private func labeled(_ key: String, _ value: some View) -> some View {
        HStack {
            Text(L10n.string(key))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize()
            Spacer(minLength: CoderMetrics.space8)
            value
        }
    }
}

/// One enabled model's threshold row.
private struct CompactionModelRow: View {
    let model: CompactionSettingsModel
    let config: ChatModel
    /// Room for the "%" suffix, which grows with the text ("7O%" at AX5
    /// with a fixed 20 pt).
    @ScaledMetric(relativeTo: .caption) private var suffixWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            CompactionColumns(
                model: modelCell,
                defaultValue: Text(verbatim: "\(config.compressionThreshold)%")
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentSecondary),
                threshold: thresholdField,
                effective: effectiveView
            )
            if let rowError = model.rowErrors[config.id] {
                Text(verbatim: rowError)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
            }
            if model.isInvalid(config.id) {
                Text(L10n.string("compaction.threshold.validation"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
            } else if model.isDraftDisablingCompaction(config.id) {
                Text(model.disablingCompactionWarning(config.id))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            rowActions
        }
        .surfaceListRow()
    }

    private var modelCell: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.modelLabel(config))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(model.providerLabel(config))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            Text(model.contextText(config.id))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            if let compactsAt = model.compactsAtText(config.id) {
                Text(compactsAt)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }

    @ViewBuilder
    private var effectiveView: some View {
        switch model.effectiveValue(config.id) {
        case .off:
            Text(L10n.string("compaction.effective.off"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentSecondary)
        case .percent(let label):
            Text(label)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
        case nil:
            Color.clear.frame(height: 0)
        }
    }

    /// The threshold field with its "%" suffix
    /// (`CompactionThresholdRow`, `UserCompactionThresholdSettings.tsx:377-495`).
    private var thresholdField: some View {
        TextField(
            String(config.compressionThreshold),
            text: Binding(
                get: { model.draftValue(config.id) },
                set: { model.setDraft(config.id, $0) }
            )
        )
        .keyboardType(.numberPad)
        .coderTextStyle(.rowTitle, size: 15)
        .multilineTextAlignment(.trailing)
        .padding(.vertical, 4)
        .padding(.trailing, suffixWidth)
        .overlay(alignment: .trailing) {
            Text("%")
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.trailing, 6)
                .allowsHitTesting(false)
        }
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(CoderColor.surfaceTertiary)
        )
        .disabled(model.mutatingModels.contains(config.id))
        .accessibilityLabel(L10n.string("compaction.column.threshold"))
    }

    /// The threshold cell's buttons, on their own line under the row.
    @ViewBuilder
    private var rowActions: some View {
        if model.isDirty(config.id) {
            HStack(spacing: CoderMetrics.space8) {
                Spacer(minLength: 0)
                Button(L10n.string("compaction.save")) { model.save(config.id) }
                    .secondaryActionStyle()
                    .controlSize(.small)
                    .disabled(!model.canSave(config.id))
                Button(L10n.string("compaction.cancel")) { model.cancelDraft(config.id) }
                    .secondaryActionStyle()
                    .controlSize(.small)
                    .disabled(model.mutatingModels.contains(config.id))
            }
        } else if model.showsSavedFor.contains(config.id) {
            HStack {
                Spacer(minLength: 0)
                Label(L10n.string("compaction.saved"), systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.success)
            }
        } else if model.existingOverride(config.id) != nil {
            HStack {
                Spacer(minLength: 0)
                Button {
                    model.reset(config.id)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .secondaryActionStyle()
                .controlSize(.small)
                .disabled(model.mutatingModels.contains(config.id))
                .accessibilityLabel(L10n.format("compaction.reset", config.compressionThreshold))
            }
        }
    }
}
