import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// One value of the "Effective" column
/// (`EffectiveCompactionThreshold`, `UserCompactionThresholdSettings.tsx:177-250`).
public enum CompactionEffectiveValue: Equatable, Sendable {
    case off
    /// The formatted percent, including the "%" sign.
    case percent(String)
}

/// Screen section 9.5, "Compaction". Mirrors
/// `AgentSettingsCompactionPage.tsx` and `UserCompactionThresholdSettings.tsx`:
/// every organization's models, the user's thresholds, the organization
/// compaction overrides and the provider list, with per-model drafts.
@MainActor
@Observable
public final class CompactionSettingsModel {
    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    /// Typed drafts by model config ID; absent means the field shows the
    /// saved override, else the model default.
    public private(set) var drafts: [String: String] {
        get { kept.thresholds }
        set { kept.thresholds = newValue }
    }
    @ObservationIgnored private let kept: CompactionDrafts
    /// Per-row failure text, shown under the model name
    /// (`UserCompactionThresholdSettings.tsx:594-641`).
    public private(set) var rowErrors: [String: String] = [:]
    /// Models with a save or reset in flight.
    public private(set) var mutatingModels: Set<String> = []
    /// Models showing the temporary saved indicator (`useTemporarySavedState`).
    public private(set) var showsSavedFor: Set<String> = []
    public var selectedOrganizationID: String?
    @ObservationIgnored private var savedIndicatorTasks: [String: Task<Void, Never>] = [:]

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService, drafts: FormDrafts = FormDrafts()) {
        self.cache = cache
        kept = drafts.form("compaction") { CompactionDrafts() }
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        queries.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        queries.observe(QueryDefinition(key: .userCompactionThresholds, fetch: service.compactionThresholds))
        queries.observe(QueryDefinition(key: .userChatProviderConfigs, fetch: service.providerKeys))
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    /// Models and model overrides are per organization; call whenever the
    /// organization list changes (`useOrganizationChatModels`,
    /// `AgentSettingsCompactionPage.tsx:21-30`).
    public func syncOrganizationQueries() {
        guard let organizations else { return }
        for organization in organizations {
            let id = organization.id
            let models = service.chatModels
            let overrides = service.organizationModelOverrides
            queries.observe(QueryDefinition(
                key: .organizationChatModels(organizationID: id),
                fetch: { try await models(id) }
            ))
            queries.observe(QueryDefinition(
                key: .organizationChatModelOverrides(organizationID: id),
                fetch: { try await overrides(id) }
            ))
        }
    }

    public func retryThresholds() { cache.invalidate(.key(.userCompactionThresholds)) }

    public func retryModels() {
        for organization in organizations ?? [] {
            cache.invalidate(.key(.organizationChatModels(organizationID: organization.id)))
            cache.invalidate(.key(.organizationChatModelOverrides(organizationID: organization.id)))
        }
    }

    // MARK: Loaded data

    public var organizations: [Organization]? { cache.data(.organizations, as: [Organization].self) }

    var providerInfo: [String: CompactionProviderInfo] {
        let keys = cache.data(.userChatProviderConfigs, as: [UserAIProviderKeyConfig].self) ?? []
        return Dictionary(
            keys.map { config in
                (
                    config.provider.id,
                    CompactionProviderInfo(
                        provider: config.provider.type.rawValue,
                        displayName: config.provider.displayName.isEmpty
                            ? config.provider.type.rawValue : config.provider.displayName
                    )
                )
            },
            uniquingKeysWith: { _, rhs in rhs }
        )
    }

    var models: [ChatModel] {
        guard let organizations else { return [] }
        return organizations.flatMap {
            cache.data(.organizationChatModels(organizationID: $0.id), as: OrganizationChatModelsResponse.self)?.models ?? []
        }
    }

    public var enabledModels: [ChatModel] { models.filter(\.enabled) }

    var thresholds: UserChatCompactionThresholds? {
        cache.data(.userCompactionThresholds, as: UserChatCompactionThresholds.self)
    }

    /// The saved user thresholds by model config ID
    /// (`UserCompactionThresholdSettings.tsx:554-561`).
    public var overridesByModelID: [String: Int] {
        Dictionary(uniqueKeysWithValues: (thresholds?.thresholds ?? []).map { ($0.modelConfigID, $0.thresholdPercent) })
    }

    /// Organizations with at least one enabled model
    /// (`UserCompactionThresholdSettings.tsx:540-542`).
    public var organizationOptions: [Organization] {
        let enabledIDs = Set(enabledModels.map(\.organizationID))
        return (organizations ?? []).filter { enabledIDs.contains($0.id) }
    }

    /// The selection, else the default organization, else the first option
    /// (`UserCompactionThresholdSettings.tsx:543-548`).
    public var activeOrganization: Organization? {
        let options = organizationOptions
        return options.first { $0.id == selectedOrganizationID }
            ?? options.first(where: \.isDefault)
            ?? options.first
    }

    public var visibleModels: [ChatModel] {
        guard let active = activeOrganization else { return enabledModels }
        return enabledModels.filter { $0.organizationID == active.id }
    }

    public var thresholdsState: QueryState { cache.state(.userCompactionThresholds) }
    public var thresholdsError: (any Error)? { thresholds == nil ? thresholdsState.error : nil }

    var modelsLoading: Bool {
        (organizations ?? []).contains {
            cache.state(.organizationChatModels(organizationID: $0.id)).isLoading
                || cache.state(.organizationChatModelOverrides(organizationID: $0.id)).isLoading
        }
    }

    /// `organizationModels.error ?? organizationModels.partialError`
    /// (`AgentSettingsCompactionPage.tsx:61`).
    var modelsError: (any Error)? {
        for organization in organizations ?? [] {
            let key = QueryKey.organizationChatModels(organizationID: organization.id)
            if cache.data(key, as: OrganizationChatModelsResponse.self) == nil,
               let error = cache.state(key).error {
                return error
            }
        }
        return nil
    }

    /// `organizationOverrideNotLoaded`: a failed overrides fetch with nothing
    /// cached, for an organization that has threshold rows
    /// (`resolveCompactionTriggersByOrganization`, `compactionTriggers.ts:203-237`).
    public func isOrganizationOverrideNotLoaded(_ organizationID: String) -> Bool {
        let key = QueryKey.organizationChatModelOverrides(organizationID: organizationID)
        guard cache.data(key, as: ChatModelOverridesResponse.self) == nil,
              cache.state(key).error != nil else { return false }
        return models.contains { $0.organizationID == organizationID && $0.enabled }
    }

    /// Whether the sub-heading's second sentence mentions organization
    /// overrides (`UserCompactionThresholdSettings.tsx:659-665`).
    public var mayHaveOrganizationOverride: Bool {
        if modelsLoading { return true }
        guard let organizations else { return false }
        return organizations.contains { organizationTrigger(for: $0.id) != nil }
            || organizations.contains { isOrganizationOverrideNotLoaded($0.id) }
    }

    // MARK: Rows

    func modelConfig(_ modelID: String) -> ChatModel? { models.first { $0.id == modelID } }

    public func existingOverride(_ modelID: String) -> Int? { overridesByModelID[modelID] }

    /// `getModelLabel`: `display_name.trim() || model || id`.
    public func modelLabel(_ config: ChatModel) -> String {
        CoderModels.modelLabel(config)
    }

    /// `provider?.displayName || formatProviderLabel(provider?.provider ?? "")`.
    public func providerLabel(_ config: ChatModel) -> String {
        if let displayName = providerInfo[config.aiProviderID]?.displayName, !displayName.isEmpty {
            return displayName
        }
        return Self.formatProviderLabel(providerInfo[config.aiProviderID]?.provider ?? "")
    }

    /// `parseThresholdDraft`: whole digits only, 0 to 100.
    public static func parseThresholdDraft(_ value: String) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = CharacterSet(charactersIn: "0123456789")
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ digits.contains($0) }),
              let parsed = Int(trimmed), (0...100).contains(parsed) else { return nil }
        return parsed
    }

    /// The field's current text: the draft, else the saved override, else empty
    /// (`UserCompactionThresholdSettings.tsx:288-289`).
    public func draftValue(_ modelID: String) -> String {
        if let draft = drafts[modelID] { return draft }
        if let override = existingOverride(modelID) { return String(override) }
        return ""
    }

    public func parsedDraft(_ modelID: String) -> Int? { Self.parseThresholdDraft(draftValue(modelID)) }

    /// `isThresholdDraftDirty`: an emptied field counts as dirty exactly when
    /// an override exists (`UserCompactionThresholdSettings.tsx:94-101`).
    public func isDirty(_ modelID: String) -> Bool {
        guard let draft = drafts[modelID] else { return false }
        let override = existingOverride(modelID)
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return override != nil }
        return Self.parseThresholdDraft(draft) != override
    }

    public func isInvalid(_ modelID: String) -> Bool {
        parsedDraft(modelID) == nil && (!draftValue(modelID).isEmpty || isDirty(modelID))
    }

    /// Only warns for a user-typed 100, never a loaded value
    /// (`UserCompactionThresholdSettings.tsx:293-296`).
    public func isDraftDisablingCompaction(_ modelID: String) -> Bool {
        draftValue(modelID) == "100" && drafts[modelID] != nil
    }

    /// The three tooltip cases for a typed 100
    /// (`UserCompactionThresholdSettings.tsx:316-326`).
    public func disablingCompactionWarning(_ modelID: String) -> String {
        if let config = modelConfig(modelID) {
            let organization = organizationTrigger(for: config.organizationID)
            let beyondWindow = organization.map {
                isCompactionPointBeyondWindow($0.pointTokens, config.contextLimit)
            } ?? false
            if let organization, !beyondWindow,
               let percent = compactionPointAsPercent(organization.pointTokens, config.contextLimit) {
                return L10n.format("compaction.warning.100.override", formatCompactionPercent(percent))
            }
            if isOrganizationOverrideNotLoaded(config.organizationID) {
                return L10n.string("compaction.warning.100.overrideNotLoaded")
            }
        }
        return L10n.string("compaction.warning.100.model")
    }

    /// The percent the chat trigger would use once this draft is saved: the
    /// parsed draft, else the model default when the field is empty
    /// (`UserCompactionThresholdSettings.tsx:331-333`); nil for an invalid,
    /// non-empty draft.
    func effectiveThresholdPercent(_ modelID: String) -> Int? {
        guard let config = modelConfig(modelID) else { return nil }
        if let parsed = parsedDraft(modelID) { return parsed }
        return draftValue(modelID).isEmpty ? config.compressionThreshold : nil
    }

    public func canSave(_ modelID: String) -> Bool {
        isDirty(modelID) && parsedDraft(modelID) != nil && !mutatingModels.contains(modelID)
    }

    /// The "Effective" column; nil when the draft is invalid.
    public func effectiveValue(_ modelID: String) -> CompactionEffectiveValue? {
        guard let config = modelConfig(modelID), let percent = effectiveThresholdPercent(modelID) else { return nil }
        let chat = CompactionTrigger(thresholdPercent: percent, contextLimit: config.contextLimit)
        if let organization = organizationTrigger(for: config.organizationID),
           bindingCompactionTriggerSource(chat: chat, organization: organization.trigger) == .organization,
           let label = compactionPointAsPercent(organization.pointTokens, config.contextLimit)
            .map(formatCompactionPercent) {
            return isCompactionPointBeyondWindow(organization.pointTokens, config.contextLimit)
                ? .off : .percent("\(label)%")
        }
        return percent >= CompactionTrigger.disabledThresholdPercent
            ? .off : .percent("\(percent)%")
    }

    /// "{context limit} tokens" or "Unknown"
    /// (`UserCompactionThresholdSettings.tsx:145-149`).
    public func contextText(_ modelID: String) -> String {
        guard let config = modelConfig(modelID) else { return L10n.string("compaction.context.unknown") }
        return config.contextLimit > 0
            ? L10n.format("compaction.context.tokens", formatContextLimit(config.contextLimit))
            : L10n.string("compaction.context.unknown")
    }

    /// "Compacts at ~{tokens}" when the binding trigger point falls inside the
    /// model's window (`UserCompactionThresholdSettings.tsx:135-154`).
    public func compactsAtText(_ modelID: String) -> String? {
        guard let config = modelConfig(modelID),
              let percent = effectiveThresholdPercent(modelID) else { return nil }
        let chat = CompactionTrigger(thresholdPercent: percent, contextLimit: config.contextLimit)
        let organization = organizationTrigger(for: config.organizationID)
        guard let point = bindingCompactionTriggerPoint(chat: chat, organization: organization),
              !isCompactionPointBeyondWindow(point, config.contextLimit) else { return nil }
        return L10n.format("compaction.context.compactsAt", formatContextLimit(point))
    }

    // MARK: Organization overrides

    /// The organization's compaction override trigger: 80% of the override
    /// model's window. Provider rows come from the organization model
    /// responses, as `resolveCompactionTriggersByOrganization` takes them
    /// (`AgentSettingsCompactionPage.tsx:50-58`), so the trigger is settled
    /// once the rows stop loading.
    func organizationTrigger(for organizationID: String) -> OrganizationCompactionTrigger? {
        let overrides = cache.data(
            .organizationChatModelOverrides(organizationID: organizationID),
            as: ChatModelOverridesResponse.self
        )
        return resolveOrganizationCompactionTrigger(
            modelConfigID: compactionOverrideModelConfigID(overrides),
            models: models.filter { $0.organizationID == organizationID },
            providerInfoByID: providerInfoByIDFromDescriptors(organizationProviders)
        )
    }

    /// `organizationModels.providers`: every organization's provider rows
    /// (`useOrganizationChatModels.ts:26`).
    var organizationProviders: [ChatModelProviderDescriptor] {
        (organizations ?? []).flatMap {
            cache.data(.organizationChatModels(organizationID: $0.id), as: OrganizationChatModelsResponse.self)?.providers ?? []
        }
    }

    // MARK: Actions

    /// The field holds at most 3 characters (`Input maxLength={3}`).
    public func setDraft(_ modelID: String, _ value: String) {
        drafts[modelID] = String(value.prefix(3))
        rowErrors[modelID] = nil
    }

    public func cancelDraft(_ modelID: String) {
        drafts[modelID] = nil
        rowErrors[modelID] = nil
    }

    public func discardDrafts() { drafts = [:] }

    /// `PUT /api/v2/chats/config/user-compaction-thresholds/{modelConfigId}`,
    /// then refetch the thresholds (`AgentSettingsCompactionPage.tsx:38-41`).
    public func save(_ modelID: String) {
        guard let percent = parsedDraft(modelID), canSave(modelID) else { return }
        mutatingModels.insert(modelID)
        rowErrors[modelID] = nil
        let draft = drafts[modelID]
        let update = service.updateCompactionThreshold
        Task {
            defer { mutatingModels.remove(modelID) }
            do {
                try await update(modelID, percent)
                cache.invalidate(.key(.userCompactionThresholds))
                finish(modelID, draft)
                rowErrors[modelID] = nil
                showSavedIndicator(modelID)
            } catch {
                rowErrors[modelID] = errorMessage(error, fallback: L10n.string("compaction.save.failed"))
            }
        }
    }

    /// `DELETE` on the same path, then refetch
    /// (`AgentSettingsCompactionPage.tsx:43-45`).
    public func reset(_ modelID: String) {
        guard existingOverride(modelID) != nil, !mutatingModels.contains(modelID) else { return }
        mutatingModels.insert(modelID)
        rowErrors[modelID] = nil
        let draft = drafts[modelID]
        let delete = service.deleteCompactionThreshold
        Task {
            defer { mutatingModels.remove(modelID) }
            do {
                try await delete(modelID)
                cache.invalidate(.key(.userCompactionThresholds))
                finish(modelID, draft)
                rowErrors[modelID] = nil
            } catch {
                rowErrors[modelID] = errorMessage(error, fallback: L10n.string("compaction.reset.failed"))
            }
        }
    }

    /// The page can have opened again meanwhile, with a newer draft.
    private func finish(_ modelID: String, _ draft: String?) {
        if drafts[modelID] == draft { drafts[modelID] = nil }
    }

    /// Whether the pushed screen must ask before leaving
    /// (`useUnsavedChangesPrompt`, `UserCompactionThresholdSettings.tsx:643-647`).
    public var hasUnsavedDrafts: Bool { drafts.contains { isDirty($0.key) } }

    /// `useTemporarySavedState`: 2.5 s.
    private func showSavedIndicator(_ modelID: String) {
        showsSavedFor.insert(modelID)
        savedIndicatorTasks[modelID]?.cancel()
        savedIndicatorTasks[modelID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.showsSavedFor.remove(modelID)
        }
    }

    /// `formatProviderLabel` (`utils/aiProviders.ts`).
    static func formatProviderLabel(_ provider: String) -> String {
        let normalized = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "openai": return "OpenAI"
        case "anthropic": return "Anthropic"
        case "azure": return "Azure OpenAI"
        case "bedrock": return "AWS Bedrock"
        case "google": return "Google"
        case "openai-compat", "openai-compatible", "openai_compatible": return "OpenAI-compatible"
        case "openrouter": return "OpenRouter"
        case "vercel": return "Vercel AI Gateway"
        default:
            if normalized.isEmpty { return L10n.string("compaction.context.unknown") }
            return normalized.prefix(1).uppercased() + normalized.dropFirst()
        }
    }
}

/// A provider row from the user's provider key list
/// (`providerInfoByIDFromUserConfigs`, `modelOptions.ts:174-192`).
struct CompactionProviderInfo: Sendable {
    var provider: String
    var displayName: String
}

/// The typed thresholds. It stays registered without input too, as each render of the page's parent makes
/// another model, and all of them have to share it.
@MainActor
@Observable
private final class CompactionDrafts: DraftForm {
    var thresholds: [String: String] = [:]
    var keepsDraft: Bool { true }
}
