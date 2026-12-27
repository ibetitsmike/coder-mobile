import CoderModels
import DesignKit
import SwiftUI

/// Builds the Compaction settings page, pushed onto the context sheet's
/// stack. The app injects it because settings live in another module.
public struct CompactionSettingsPage: Sendable {
    let make: @MainActor @Sendable () -> AnyView

    public init(_ make: @escaping @MainActor @Sendable () -> AnyView) {
        self.make = make
    }
}

extension EnvironmentValues {
    @Entry public var compactionSettingsPage: CompactionSettingsPage?
}

/// The usage card's Compact capsule: `/compact` without typing it, after
/// a confirmation (decision C).
struct ContextCompactButton: View {
    @Bindable var model: ComposerModel
    let onCompacted: () -> Void

    var body: some View {
        Button {
            model.askContextAction(.compact)
        } label: {
            // The spinner takes the title's place, so the card keeps its
            // layout while the request runs.
            Text(L10n.string("composer.context.compact"))
                .font(CoderTextStyle.rowTitle.font(size: 15))
                .opacity(model.isCompacting ? 0 : 1)
                .overlay {
                    if model.isCompacting {
                        ProgressView().controlSize(.small).tint(CoderColor.contentPrimary)
                    }
                }
        }
        .secondaryActionStyle(controlSize: .regular)
        // In flight it keeps its fill, which disabled drew black; the
        // model ignores a second tap.
        .disabled(model.contextCompactAvailability != .enabled && !model.isCompacting)
        .accessibilityHint(model.contextCompactAvailability == .disabled && !model.isCompacting
            ? (model.isOffline ? L10n.string("composer.offline") : L10n.string("composer.context.compactHint")) : "")
        .contextActionConfirmation(.compact, model: model, onDone: onCompacted)
    }
}

extension View {
    /// The alert that confirms `action`, presented while it is the model's
    /// pending action. An alert, not a confirmation dialog: iOS shows that
    /// as a popover on its source, and from the … menu at accessibility
    /// sizes it was a column one word wide.
    func contextActionConfirmation(_ action: ContextSheetAction, model: ComposerModel, onDone: @escaping () -> Void) -> some View {
        let copy: (title: String, message: String, confirm: String) = switch action {
        case .compact: ("composer.context.compactConfirm", "composer.context.compactConfirmMessage", "composer.context.compact")
        case .clear: ("composer.context.clearConfirm", "composer.context.clearConfirmMessage", "composer.context.clear")
        }
        return alert(
            L10n.string(copy.title),
            isPresented: Binding(
                get: { model.pendingContextAction == action },
                set: { if !$0, model.pendingContextAction == action { model.pendingContextAction = nil } }
            )
        ) {
            Button(L10n.string(copy.confirm), role: action == .clear ? .destructive : nil) {
                Task { if await model.confirmContextAction(action) { onDone() } }
            }
            Button(L10n.string("composer.context.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.string(copy.message))
        }
    }
}

/// The threshold for the chat's model: a slider from 0% to Off that saves
/// on release, where it comes from, and Reset for a saved one.
struct ContextCompactionSection: View {
    @Bindable var model: ComposerModel
    let setting: ContextCompactionSetting
    @State private var draft: Double?

    private var shownPercent: Int { draft.map { Int($0.rounded()) } ?? setting.percent }

    var body: some View {
        let display = contextCompactionDisplay(
            setting,
            percent: shownPercent,
            isDragging: draft != nil,
            organizationPercent: setting.source == .organization || draft != nil ? model.contextOrganizationCompactionPercent : nil
        )
        Section {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: display.headline)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    Text(verbatim: display.source)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Slider(
                    // Snaps to 5% steps itself: a stepped slider draws a
                    // tick for each of its 21 stops.
                    value: Binding(get: { draft ?? Double(setting.percent) }, set: { draft = ($0 / 5).rounded() * 5 }),
                    in: 0...Double(CompactionTrigger.disabledThresholdPercent)
                ) {
                    Text(L10n.string("composer.compaction.threshold"))
                } minimumValueLabel: {
                    Text(L10n.string("composer.compaction.minimum"))
                        .accessibilityHidden(true)
                } maximumValueLabel: {
                    Text(L10n.string("composer.compaction.maximum"))
                        .accessibilityHidden(true)
                } onEditingChanged: { editing in
                    if !editing { save() }
                }
                .coderTextStyle(.meta)
                // The ends stay small, so the track keeps its length at
                // accessibility sizes; the headline reads the value.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(CoderColor.contentSecondary)
                .tint(CoderColor.contentPrimary)
                .disabled(model.isSavingCompactionThreshold)
                .accessibilityValue(contextCompactionValue(shownPercent))
                .accessibilityHint(display.caption ?? "")
                if let caption = display.caption {
                    Text(verbatim: caption)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
                if let error = model.compactionThresholdError {
                    Text(verbatim: error)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            if setting.isSaved {
                Button(L10n.string("composer.compaction.reset")) {
                    Task { await model.resetCompactionThreshold() }
                }
                .foregroundStyle(CoderColor.contentPrimary)
                .disabled(model.isSavingCompactionThreshold)
            }
        } header: {
            Text(L10n.string("composer.compaction.title"))
        } footer: {
            Text(L10n.string("composer.compaction.footer"))
        }
    }

    private func save() {
        guard let draft else { return }
        let percent = Int(draft.rounded())
        guard percent != setting.percent else {
            self.draft = nil
            return
        }
        Task {
            await model.saveCompactionThreshold(percent)
            self.draft = nil
        }
    }
}
