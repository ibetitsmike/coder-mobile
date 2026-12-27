import CoderModels
import Foundation

extension ComposerModel {
    /// `ContextUsageIndicator` input: the newest usage the transcript holds.
    public var contextUsage: ContextUsage? {
        getLatestContextUsage(store?.messages ?? [], activeContextLimit: selectedModel?.contextLimit)
    }

    public var isChatPaused: Bool { chatStatus == .paused }

    /// The read-only composer's notice for another owner's chat
    /// (`ReadOnlyChatComposer.tsx:89-92`, `:140`).
    var readOnlyNotice: String? {
        guard let chat, isViewerNotOwner, !isArchived else { return nil }
        return L10n.format("readOnly.ownedBy", Self.ownerLabel(name: chat.ownerName, username: chat.ownerUsername))
    }

    /// The owner's name, else "@{username}", else "another user".
    static func ownerLabel(name: String?, username: String?) -> String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if let username = username?.trimmingCharacters(in: .whitespacesAndNewlines), !username.isEmpty { return "@\(username)" }
        return L10n.string("readOnly.anotherUser")
    }

    /// `getModelSelectorPlaceholder` (`modelOptions.ts:340-358`).
    public var modelPlaceholder: ModelSelectorPlaceholder {
        modelSelectorPlaceholder(
            options: modelOptions,
            isLoading: isModelCatalogLoading,
            hasConfiguredModels: hasConfiguredModelsInCatalog(modelCatalog),
            catalog: modelCatalog
        )
    }

    /// The message whose edit dims the ones after it
    /// (`ConversationTimeline.tsx:506-520`).
    public var editedHistoryMessageID: Int64? {
        if case .history(let id)? = loadedTarget { return id }
        return nil
    }

    /// `Edit message` is offered to the owner when no request is pending
    /// (docs/07 section 4.5).
    public func canEditHistoryMessage(_ id: Int64) -> Bool {
        !isOffline && !isViewerNotOwner && !isArchived && !isSubmissionPending && !isPendingRowID(id)
    }
}
