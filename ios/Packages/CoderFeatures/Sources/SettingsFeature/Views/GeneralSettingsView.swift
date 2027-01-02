import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

/// Screen 18, "General" (docs/10 screen 18, docs/06 section 9.1).
struct GeneralSettingsView: View {
    @Bindable var model: GeneralSettingsModel
    @State private var editor: PersonalInstructionsModel?

    var body: some View {
        List {
            instructionsSection
            if let error = model.preferencesError {
                Section {
                    SettingsLoadErrorView(error: error, onRetry: model.retryPreferences)
                        .listRowBackground(Color.clear)
                }
            } else {
                displaySection
                shortcutSection
            }
            Section {
                Label {
                    Text(L10n.string("general.footer"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("section.general"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .navigationDestination(item: $editor) { editor in
            PersonalInstructionsView(model: editor)
        }
        .overlay(alignment: .top) { CoderToastOverlay(toast: $model.toast) }
    }

    // MARK: Personal instructions

    @ViewBuilder private var instructionsSection: some View {
        Section {
            if let prompt = model.customPrompt {
                Button {
                    editor = model.makeInstructionsEditor()
                } label: {
                    HStack(alignment: .top, spacing: CoderMetrics.space12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(prompt.isEmpty ? L10n.string("general.instructions.placeholder") : prompt)
                                .coderTextStyle(.rowTitle, size: 15)
                                .foregroundStyle(prompt.isEmpty ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            if !prompt.isEmpty {
                                Text(L10n.format("general.instructions.count", prompt.count))
                                    .coderTextStyle(.caption)
                                    .foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CoderColor.contentSecondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("general.instructions.title"))
                .accessibilityValue(prompt)
                .surfaceListRow()
            } else if let error = model.customPromptState.error {
                SettingsLoadErrorView(error: error, onRetry: model.retryCustomPrompt)
                    .surfaceListRow()
            } else {
                HStack(spacing: CoderMetrics.space8) {
                    ProgressView()
                    Text(L10n.string("general.instructions.loading"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .surfaceListRow()
            }
        } header: {
            SectionLabel(L10n.string("general.instructions.title")).padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("general.instructions.help"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    // MARK: Display

    private var displaySection: some View {
        Section {
            SettingsPickerRow(
                title: L10n.string("general.thinking.title"),
                help: L10n.string("general.thinking.help"),
                selection: Binding(get: { model.thinkingDisplay }, set: model.setThinkingDisplay),
                options: [ThinkingDisplayMode.auto, .preview, .alwaysExpanded, .alwaysCollapsed],
                label: \.label
            )
            .disabled(model.isDisabled(.thinkingDisplay))
            SettingsPickerRow(
                title: L10n.string("general.shell.title"),
                help: L10n.string("general.shell.help"),
                selection: Binding(get: { model.shellDisplay }, set: model.setShellDisplay),
                options: [AgentDisplayMode.auto, .alwaysExpanded, .alwaysCollapsed],
                label: \.label
            )
            .disabled(model.isDisabled(.shellDisplay))
            SettingsPickerRow(
                title: L10n.string("general.codeDiff.title"),
                help: L10n.string("general.codeDiff.help"),
                selection: Binding(get: { model.codeDiffDisplay }, set: model.setCodeDiffDisplay),
                options: [AgentDisplayMode.auto, .alwaysExpanded, .alwaysCollapsed],
                label: \.label
            )
            .disabled(model.isDisabled(.codeDiffDisplay))
        } header: {
            SectionLabel(L10n.string("general.display")).padding(.horizontal, -16)
        }
    }

    private var shortcutSection: some View {
        Section {
            SettingsToggleRow(
                title: L10n.string("general.shortcut.title"),
                help: L10n.string("general.shortcut.help"),
                isOn: Binding(get: { model.requiresModifierToSend }, set: model.setRequiresModifierToSend)
            )
            .disabled(model.isDisabled(.sendShortcut))
        } header: {
            SectionLabel(L10n.string("general.shortcut.section")).padding(.horizontal, -16)
        }
    }
}

/// The pushed "Personal instructions" editor.
struct PersonalInstructionsView: View {
    @Bindable var model: PersonalInstructionsModel
    @State private var showsDiscard = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    var body: some View {
        List {
            Section {
                TextEditor(text: $model.draft)
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 220)
                    .focused($isFocused)
                    .disabled(model.isSaving)
                    .overlay(alignment: .topLeading) {
                        if model.draft.isEmpty {
                            Text(L10n.string("general.instructions.placeholder"))
                                .coderTextStyle(.body)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(L10n.string("general.instructions.title"))
                    .surfaceListRow()
            } footer: {
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    Text(L10n.string("general.instructions.help"))
                    if model.invisibleCharacterCount > 0 {
                        Label(invisibleWarning, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(CoderColor.warning)
                    }
                    if model.saveFailed {
                        Text(L10n.string("general.instructions.failed"))
                            .foregroundStyle(CoderColor.destructive)
                    }
                }
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("general.instructions.title"))
        .navigationBarTitleDisplayMode(.inline)
        .barBackButton(isHidden: model.isSaving, action: model.isDirty ? { showsDiscard = true } : nil)
        .confirmationDialog(L10n.string("general.discard.title"), isPresented: $showsDiscard, titleVisibility: .visible) {
            Button(L10n.string("general.discard"), role: .destructive) {
                model.discard()
                dismiss()
            }
            Button(L10n.string("general.discard.keep"), role: .cancel) {}
        }
        .toolbar {
            if model.showsSaved {
                ToolbarItem(placement: .topBarTrailing) {
                    Label(L10n.string("general.saved"), systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(CoderColor.success)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            } else if model.isDirty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.string("general.instructions.clear")) { model.clear() }
                        .disabled(!model.canClear)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.save() }
                    } label: {
                        if model.isSaving { ProgressView() } else { Text(L10n.string("general.instructions.save")) }
                    }
                    .disabled(!model.canSave)
                }
            } else if !model.draft.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.string("general.instructions.clear")) { model.clear() }
                        .disabled(!model.canClear)
                }
            }
        }
    }

    /// `InvisibleCharactersAlert.tsx`.
    private var invisibleWarning: String {
        let count = model.invisibleCharacterCount
        return count == 1 ? L10n.string("general.invisible.one") : L10n.format("general.invisible.many", count)
    }
}

/// A menu picker with the web's help text below it, across the whole row.
struct SettingsPickerRow<Value: Hashable>: View {
    let title: String
    let help: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    init(title: String, help: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        self.title = title
        self.help = help
        _selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            Picker(selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(verbatim: label(option)).tag(option)
                }
            } label: {
                Text(title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
            .pickerStyle(.menu)
            .accessibilityHint(help)
            Text(help)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .surfaceListRow()
    }
}

/// A switch with the web's help text under its title.
struct SettingsToggleRow: View {
    let title: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRowLabel(title: title, help: help)
        }
        .toggleStyle(.coderSwitch)
        .surfaceListRow()
    }
}

struct SettingsRowLabel: View {
    let title: String
    let help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(help)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A load failure with the server's message and a retry button.
struct SettingsLoadErrorView: View {
    let error: (any Error)?
    var fallback: String = L10n.string("error.generic")
    let onRetry: () -> Void

    var body: some View {
        let apiError = error as? APIError
        RetryNotice(title: apiError?.message ?? fallback, detail: apiError?.detail, retryTitle: L10n.string("error.retry"), onRetry: onRetry)
    }
}

extension ThinkingDisplayMode {
    /// `DisplayModeSettings.tsx:23-28`.
    var label: String {
        switch self {
        case .auto: L10n.string("display.auto")
        case .preview: L10n.string("display.preview")
        case .alwaysExpanded: L10n.string("display.expanded")
        case .alwaysCollapsed: L10n.string("display.collapsed")
        case .unknown(let raw): raw
        }
    }
}

extension AgentDisplayMode {
    /// `DisplayModeSettings.tsx:30-34`.
    var label: String {
        switch self {
        case .auto: L10n.string("display.auto")
        case .alwaysExpanded: L10n.string("display.expanded")
        case .alwaysCollapsed: L10n.string("display.collapsed")
        case .unknown(let raw): raw
        }
    }
}
