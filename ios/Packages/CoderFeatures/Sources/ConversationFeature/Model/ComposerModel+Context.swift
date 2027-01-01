import CoderModels
import Foundation
import QueryCache

/// The pinned workspace context's state in the context popover
/// (`ContextUsageIndicator.tsx:308-311`).
public enum PinnedContextAttention: Hashable, Sendable {
    case changed
    case error(String)
}

public enum PinnedContextTone: Hashable, Sendable {
    case warning
    case error
}

extension ComposerModel {
    /// An error wins over a change (`ContextUsageIndicator.tsx:683-695`).
    public var pinnedContextAttention: PinnedContextAttention? {
        guard let context = chat?.context else { return nil }
        if let error = context.error, !error.isEmpty { return .error(error) }
        return context.dirty ? .changed : nil
    }

    /// The trigger's glyph: an error wins, and a change or a resource the
    /// agent could not use warns (`ContextUsageIndicator.tsx:412-419`).
    public var pinnedContextTone: PinnedContextTone? {
        guard let context = chat?.context else { return nil }
        if let error = context.error, !error.isEmpty { return .error }
        return PinnedContextList(context).hasIssues ? .warning : nil
    }

    var pinnedContextList: PinnedContextList { PinnedContextList(chat?.context) }

    /// The context sheet's subtitle: the chat's project, once the project
    /// list the composer observes has it.
    var contextProjectName: String? {
        guard let projectID = chat?.projectID else { return nil }
        let name = cache.data(.chatProjects, as: [ChatProject].self)?.first { $0.id == projectID }?.name
        return name.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// `compactionThreshold` (`ChatPageContent.tsx:429-441`): unknown while
    /// the organization overrides are pending. Pending or failed user
    /// thresholds fall back to the model's own threshold.
    var compactionThreshold: ResolvedCompactionThreshold? {
        guard let chat, let organizationID else { return nil }
        let overridesKey = QueryKey.organizationChatModelOverrides(organizationID: organizationID)
        let overridesState = cache.state(overridesKey)
        guard overridesState.status != .pending else { return nil }
        let catalog = modelCatalog
        return resolveChatCompactionThreshold(
            modelID: chat.lastModelConfigID,
            userThresholds: cache.data(.userCompactionThresholds, as: UserChatCompactionThresholds.self)?.thresholds,
            models: catalog?.models,
            providerInfoByID: providerInfoByIDFromDescriptors(catalog?.providers),
            overrides: cache.data(overridesKey, as: ChatModelOverridesResponse.self),
            overridesFailed: overridesState.error != nil
        )
    }

    /// The tick and the tone's compaction point against the displayed window
    /// (`ContextUsageIndicator.tsx:298-303`).
    public var contextCompactionPercent: Double? {
        guard let compaction = compactionThreshold, let limit = displayedContextLimit else { return nil }
        return compactionThresholdPercent(compaction, contextLimit: limit)
    }

    /// The organization override's point on the displayed window, whether
    /// or not it binds; nil without one or past the window. Until usage
    /// reports a window, the chat model's own window counts.
    var contextOrganizationCompactionPercent: Double? {
        guard let organizationID, let catalog = modelCatalog,
              let limit = displayedContextLimit ?? catalog.models.first(where: { $0.id == chat?.lastModelConfigID })?.contextLimit
        else { return nil }
        let overrides = cache.data(.organizationChatModelOverrides(organizationID: organizationID), as: ChatModelOverridesResponse.self)
        guard let trigger = resolveOrganizationCompactionTrigger(
            modelConfigID: compactionOverrideModelConfigID(overrides),
            models: catalog.models,
            providerInfoByID: providerInfoByIDFromDescriptors(catalog.providers)
        ) else { return nil }
        return compactionThresholdPercent(.organization(pointTokens: trigger.pointTokens), contextLimit: limit)
    }

    /// The "Compacts at" line (`ContextUsageIndicator.tsx:294-297`).
    public var contextCompactionLabel: String? {
        guard let compaction = compactionThreshold, let limit = displayedContextLimit else { return nil }
        return compactionThresholdLabel(compaction, contextLimit: limit)
    }

    private var displayedContextLimit: Int? {
        guard let limit = contextUsage?.contextLimitTokens, limit >= 0 else { return nil }
        return limit
    }

    /// The trigger's accessible status notes (`ContextUsageIndicator.tsx:426-431`).
    public var pinnedContextNotes: [String] {
        guard let context = chat?.context else { return [] }
        var notes: [String] = []
        if let error = context.error, !error.isEmpty { notes.append(L10n.string("composer.context.noteError")) }
        if context.dirty { notes.append(L10n.string("composer.context.noteChanged")) }
        if PinnedContextList(context).hasIssues { notes.append(L10n.string("composer.context.noteIssues")) }
        return notes
    }

    /// `handleRefreshContext` (`ChatPageContent.tsx:462-469`) and the cache
    /// writes of `refreshChatContext` (`queries/chats.ts:2504-2528`).
    public func refreshContext() async {
        guard !isRefreshingContext else { return }
        isRefreshingContext = true
        defer { isRefreshingContext = false }
        do {
            let updated = try await service.refreshContext()
            let chatID = conversation.chatID
            let applyContext = { (chat: Chat) -> Chat in
                guard chat.id == chatID else { return chat }
                var chat = chat
                chat.context = updated.context
                return chat
            }
            cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { cached in
                guard var cached else { return updated }
                cached.context = updated.context
                return cached
            }
            cache.updateInfiniteChatsCache { $0.map(applyContext) }
            cache.updateChildInParentCache(chatID, applyContext)
            showNotice(L10n.string("composer.context.refreshed"), style: .info)
        } catch is CancellationError {
        } catch {
            showNotice(L10n.string("composer.context.refreshFailed"), style: .error)
        }
    }
}

/// `compactionThresholdLabel` (`compactionTriggers.ts:263-283`): the
/// threshold against the displayed window, with the override status.
func compactionThresholdLabel(_ compaction: ResolvedCompactionThreshold, contextLimit: Int) -> String? {
    let percent = compactionThresholdPercent(compaction, contextLimit: contextLimit)
    switch compaction {
    case .organization:
        return percent.map { L10n.format("composer.context.compactsAtOrganization", formatCompactionPercent($0)) }
    case .chat(_, _, let notLoaded):
        if let percent {
            return L10n.format(notLoaded ? "composer.context.compactsAtNotLoaded" : "composer.context.compactsAt", formatCompactionPercent(percent))
        }
        return notLoaded ? L10n.string("composer.context.compactionOffNotLoaded") : nil
    }
}
