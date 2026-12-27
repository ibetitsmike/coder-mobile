import CoderAPI
import CoderModels
import Foundation
import QueryCache

/// Whether the context sheet offers Compact.
public enum ContextCompactAvailability: Equatable, Sendable {
    /// A viewer or an archived chat, which the server would refuse.
    case hidden
    /// The turn is still running; the server compacts only an idle chat.
    case disabled
    case enabled
}

/// Whether the context sheet's … menu offers Clear context, mirroring
/// chatd's `ClearContext` transition (`chatstate/transition.go:65-75` at
/// 5f61a045ab): the owner's chat, not archived, idle or errored with an
/// empty queue.
public enum ContextClearAvailability: Equatable, Sendable {
    /// A viewer or an archived chat, which the server would refuse.
    case hidden
    /// A turn is running.
    case running
    /// Messages wait in the queue.
    case queued
    case enabled
}

/// A context sheet action that asks first.
public enum ContextSheetAction: Equatable, Sendable {
    case compact
    case clear
}

/// Where the chat's compaction threshold comes from.
public enum ContextCompactionSource: Equatable, Sendable {
    case saved
    case modelDefault
    /// A lower organization override compacts first.
    case organization
}

/// The context sheet's threshold card for the chat's model.
public struct ContextCompactionSetting: Equatable, Sendable {
    public let modelID: String
    public let modelName: String
    /// The user's saved threshold, else the model's; 100 is off.
    public let percent: Int
    public let source: ContextCompactionSource
    /// The user saved a threshold, which Reset deletes. It may be saved
    /// while the organization's binds.
    public let isSaved: Bool
}

extension ComposerModel {
    public var contextCompactAvailability: ContextCompactAvailability {
        guard chat != nil, store != nil, !isViewerNotOwner, !isArchived else { return .hidden }
        if isOffline { return .disabled }
        return isBusy || isCompacting || isClearing ? .disabled : .enabled
    }

    public var contextClearAvailability: ContextClearAvailability {
        guard chat != nil, store != nil, !isViewerNotOwner, !isArchived else { return .hidden }
        if isOffline { return .running }
        if isBusy || isCompacting || isClearing { return .running }
        return queuedMessages.isEmpty ? .enabled : .queued
    }

    /// Opens the action's confirmation dialog when the action is available.
    public func askContextAction(_ action: ContextSheetAction) {
        let available = switch action {
        case .compact: contextCompactAvailability == .enabled
        case .clear: contextClearAvailability == .enabled
        }
        if available { pendingContextAction = action }
    }

    /// The dialog's confirm button. It names its action, as the dialog
    /// clears the pending one before the button runs. True once the server
    /// accepted it, so the sheet can close.
    public func confirmContextAction(_ action: ContextSheetAction) async -> Bool {
        pendingContextAction = nil
        switch action {
        case .compact: return await compactFromContext()
        case .clear: return await clearFromContext()
        }
    }

    /// Clear context: `POST /chats/{id}/clear`, as `/clear` runs it. The
    /// server keeps the transcript and clears the chat's error.
    func clearFromContext() async -> Bool {
        guard contextClearAvailability == .enabled else { return false }
        isClearing = true
        clearError = nil
        defer { isClearing = false }
        let slash = service.slash
        let request = trackSubmission {
            _ = try await slash.clear()
            self.cache.invalidateChatEntity(self.chatID)
        } onError: {}
        do {
            try await request.value
            return true
        } catch is CancellationError {
            return false
        } catch {
            clearError = errorMessage(error, fallback: L10n.string("composer.slash.clear.failed"))
            return false
        }
    }

    /// The Compact capsule: `POST /chats/{id}/compact`, as `/compact` runs
    /// it. True once the server accepted it, so the sheet can close.
    func compactFromContext() async -> Bool {
        guard contextCompactAvailability == .enabled, let store else { return false }
        isCompacting = true
        compactError = nil
        defer { isCompacting = false }
        let request = trackSubmission {
            try await self.requestCompaction(on: store)
            self.cache.invalidateChatEntity(self.chatID)
        } onError: {}
        do {
            try await request.value
            return true
        } catch is CancellationError {
            return false
        } catch {
            compactError = errorMessage(error, fallback: L10n.string("composer.slash.compact.failed"))
            return false
        }
    }

    /// Nil while the model or the organization overrides are unknown, and
    /// for a chat the viewer cannot change.
    public var contextCompactionSetting: ContextCompactionSetting? {
        guard !isViewerNotOwner, !isArchived, let chat, let resolved = compactionThreshold,
              let config = modelCatalog?.models.first(where: { $0.id == chat.lastModelConfigID }) else { return nil }
        let saved = cache.data(.userCompactionThresholds, as: UserChatCompactionThresholds.self)?
            .thresholds.first { $0.modelConfigID == config.id }?.thresholdPercent
        let source: ContextCompactionSource = switch resolved {
        case .organization: .organization
        case .chat: saved == nil ? .modelDefault : .saved
        }
        return ContextCompactionSetting(
            modelID: config.id,
            modelName: modelLabel(config),
            percent: saved ?? config.compressionThreshold,
            source: source,
            isSaved: saved != nil
        )
    }

    /// `PUT` the threshold for the chat's model, then refetch the thresholds
    /// (`AgentSettingsCompactionPage.tsx:38-41`).
    public func saveCompactionThreshold(_ percent: Int) async {
        guard let setting = contextCompactionSetting, !isSavingCompactionThreshold else { return }
        let modelID = setting.modelID
        let update = service.updateCompactionThreshold
        await mutateCompactionThreshold(fallback: "composer.compaction.saveFailed") {
            try await update(modelID, percent)
        } apply: { thresholds in
            thresholds.removeAll { $0.modelConfigID == modelID }
            thresholds.append(UserChatCompactionThreshold(modelConfigID: modelID, thresholdPercent: percent))
        }
    }

    /// `DELETE` the saved threshold (`AgentSettingsCompactionPage.tsx:43-45`).
    public func resetCompactionThreshold() async {
        guard let setting = contextCompactionSetting, setting.isSaved, !isSavingCompactionThreshold else { return }
        let modelID = setting.modelID
        let delete = service.deleteCompactionThreshold
        await mutateCompactionThreshold(fallback: "composer.compaction.resetFailed") {
            try await delete(modelID)
        } apply: { thresholds in
            thresholds.removeAll { $0.modelConfigID == modelID }
        }
    }

    /// A reopened sheet starts without the last one's failures.
    func clearContextSheetErrors() {
        compactError = nil
        clearError = nil
        compactionThresholdError = nil
    }

    /// The saved list takes the change at once, so the card and the "Compacts
    /// at" line agree before the refetch lands.
    private func mutateCompactionThreshold(
        fallback: String,
        _ request: @escaping @Sendable () async throws -> Void,
        apply: (inout [UserChatCompactionThreshold]) -> Void
    ) async {
        isSavingCompactionThreshold = true
        compactionThresholdError = nil
        defer { isSavingCompactionThreshold = false }
        do {
            try await request()
            var thresholds = cache.data(.userCompactionThresholds, as: UserChatCompactionThresholds.self)?.thresholds ?? []
            apply(&thresholds)
            cache.setData(.userCompactionThresholds, as: UserChatCompactionThresholds.self) { _ in
                UserChatCompactionThresholds(thresholds: thresholds)
            }
            cache.invalidate(.key(.userCompactionThresholds))
        } catch is CancellationError {
        } catch {
            compactionThresholdError = errorMessage(error, fallback: L10n.string(fallback))
        }
    }
}

/// The threshold card's headline: "Compacts at 40%", or off at 100.
func contextCompactionHeadline(_ percent: Int) -> String {
    guard percent < CompactionTrigger.disabledThresholdPercent else { return L10n.string("composer.compaction.off") }
    return L10n.format("composer.context.compactsAt", formatCompactionPercent(Double(percent)))
}

/// The slider's spoken value: "40%", or "Off" at 100.
func contextCompactionValue(_ percent: Int) -> String {
    guard percent < CompactionTrigger.disabledThresholdPercent else { return L10n.string("composer.compaction.maximum") }
    return formatCompactionPercent(Double(percent)) + "%"
}

/// What the threshold card says with the slider at `percent`.
public struct ContextCompactionDisplay: Equatable, Sendable {
    public let headline: String
    public let source: String
    /// Set while the organization override applies: the user's own value,
    /// and why it does not.
    public let caption: String?
}

/// The organization override applies when it compacts sooner than the
/// user's threshold or that one is off; a tie keeps the user's
/// (`bindingCompactionTriggerSource`, `coderd/x/chatd/turn_environment.go:1146-1157`).
/// `organizationPercent` is the override's point on the displayed window.
/// While the slider moves the comparison is made here; at rest the
/// resolved source decides.
func contextCompactionDisplay(
    _ setting: ContextCompactionSetting,
    percent: Int,
    isDragging: Bool,
    organizationPercent: Double?
) -> ContextCompactionDisplay {
    let isOff = percent >= CompactionTrigger.disabledThresholdPercent
    let organizationApplies: Bool = if isDragging, let organizationPercent {
        isOff || Double(percent) > organizationPercent
    } else {
        setting.source == .organization
    }
    if organizationApplies {
        let headline = organizationPercent.map {
            L10n.format("composer.context.compactsAt", formatCompactionPercent($0))
        } ?? contextCompactionHeadline(percent)
        let caption = isOff
            ? L10n.string("composer.compaction.organizationCaptionOff")
            : L10n.format("composer.compaction.organizationCaption", contextCompactionValue(percent))
        return ContextCompactionDisplay(
            headline: headline, source: L10n.string("composer.compaction.organization"), caption: caption
        )
    }
    let isSaved = isDragging ? percent != setting.percent || setting.isSaved : setting.isSaved
    return ContextCompactionDisplay(
        headline: contextCompactionHeadline(percent),
        source: isSaved
            ? L10n.format("composer.compaction.saved", setting.modelName)
            : L10n.string("composer.compaction.modelDefault"),
        caption: nil
    )
}
