import Foundation

// Option building and effort resolution from AgentsPage/utils/modelOptions.ts
// and AgentsPage/utils/reasoningEffort.ts.
// Helpers that depend on types outside this milestone's dump
// (ChatProviderConfig, UserChatProviderConfig, normalizeProvider) are not
// ported: hasConfiguredProviderConfigs, countConfiguredProviderConfigs,
// getUnsupportedProviderNames, providerInfoByIDFromUserConfigs and
// toEnabledModelSelectorOptions.

/// Mirrors `ModelSelectorOption` from ModelSelector.tsx, as built by
/// `getModelOptionsFromModels`.
public struct ModelSelectorOption: Hashable, Sendable, Identifiable {
    public var id: String
    public var provider: String
    public var providerID: String
    public var providerLabel: String?
    public var providerIcon: String?
    public var model: String
    public var displayName: String
    public var contextLimit: Int?
    public var reasoningEffortDefault: String?
    public var reasoningEfforts: [String]?

    public init(
        id: String,
        provider: String,
        providerID: String,
        providerLabel: String? = nil,
        providerIcon: String? = nil,
        model: String,
        displayName: String,
        contextLimit: Int? = nil,
        reasoningEffortDefault: String? = nil,
        reasoningEfforts: [String]? = nil
    ) {
        self.id = id
        self.provider = provider
        self.providerID = providerID
        self.providerLabel = providerLabel
        self.providerIcon = providerIcon
        self.model = model
        self.displayName = displayName
        self.contextLimit = contextLimit
        self.reasoningEffortDefault = reasoningEffortDefault
        self.reasoningEfforts = reasoningEfforts
    }
}

/// The nil UUID (all zeros) is the backend sentinel for an unset reference:
/// a stored model, a chat's workspace or its project.
public let nilUUID = "00000000-0000-0000-0000-000000000000"

/// The provider metadata `getModelOptionsFromModels` reads, keyed by the
/// provider row's `id`.
public struct ProviderInfo: Hashable, Sendable {
    public var provider: String
    public var displayName: String
    public var icon: String
    /// Absent is treated as enabled.
    public var enabled: Bool?
    public var available: Bool?

    public init(
        provider: String,
        displayName: String,
        icon: String,
        enabled: Bool? = nil,
        available: Bool? = nil
    ) {
        self.provider = provider
        self.displayName = displayName
        self.icon = icon
        self.enabled = enabled
        self.available = available
    }
}

/// `providerInfoByIDFromDescriptors`: provider descriptors use `id`.
public func providerInfoByIDFromDescriptors(
    _ descriptors: [ChatModelProviderDescriptor]?
) -> [String: ProviderInfo] {
    var infoByID: [String: ProviderInfo] = [:]
    for descriptor in descriptors ?? [] {
        infoByID[descriptor.id] = ProviderInfo(
            provider: descriptor.type,
            displayName: descriptor.displayName,
            icon: descriptor.icon,
            enabled: descriptor.enabled,
            available: descriptor.available
        )
    }
    return infoByID
}

/// `hasConfiguredModelsInCatalog`: the catalog carries at least one model row.
public func hasConfiguredModelsInCatalog(_ catalog: OrganizationChatModelsResponse?) -> Bool {
    (catalog?.models.count ?? 0) > 0
}

/// `hasUserFixableProviders`: some provider needs only a user API key.
public func hasUserFixableProviders(_ catalog: OrganizationChatModelsResponse?) -> Bool {
    catalog?.providers.contains(where: { $0.unavailableReason?.rawValue == "user_api_key_required" }) ?? false
}

/// Reports whether a stored model reference is unset. A blank string and the
/// nil UUID both mean "no selection", so callers handle them identically.
public func isUnsetModelRef(_ ref: String?) -> Bool {
    let normalized = trimmed(ref ?? "")
    return normalized.isEmpty || normalized == nilUUID
}

/// Resolves a stored ChatModel ID to the ID of a matching model option.
/// Returns the matched option ID, or an empty string when the stored ID is
/// unset or no longer matches an available option.
public func resolveModelOptionID(_ storedRef: String?, options: [ModelSelectorOption]) -> String {
    if isUnsetModelRef(storedRef) {
        return ""
    }
    let normalized = trimmed(storedRef ?? "")
    return options.first(where: { $0.id == normalized })?.id ?? ""
}

/// Reports whether a stored model ID no longer matches an available option.
/// Blank and nil UUID references mean no selection, so they are not
/// unavailable.
public func isUnavailableHistoricalModelID(_ storedRef: String?, options: [ModelSelectorOption]) -> Bool {
    !isUnsetModelRef(storedRef) && resolveModelOptionID(storedRef, options: options) == ""
}

/// Returns the usable default model ID for one organization. Returns an empty
/// string when the default is unavailable.
public func usableDefaultModelID(
    models: [ChatModel],
    options: [ModelSelectorOption],
    organizationID: String
) -> String {
    if organizationID.isEmpty {
        return ""
    }
    let defaultConfig = models.first(where: { $0.organizationID == organizationID && $0.isDefault == true })
    return resolveModelOptionID(defaultConfig?.id, options: options)
}

/// `getModelLabel`.
public func modelLabel(_ model: ChatModel) -> String {
    let name = trimmed(model.displayName)
    if !name.isEmpty { return name }
    if !model.model.isEmpty { return model.model }
    return model.id
}

/// Drops models whose provider row is disabled or missing. Provider
/// descriptors include disabled providers.
func filterModelsWithEnabledProvider(
    _ models: [ChatModel],
    _ providerInfoByID: [String: ProviderInfo]
) -> [ChatModel] {
    models.filter { model in
        guard let info = providerInfoByID[model.aiProviderID] else { return false }
        return info.enabled != false
    }
}

/// The model options for one organization:
/// `resolveModelSelector(organizationID, catalog).options`.
public func modelOptions(
    from catalog: OrganizationChatModelsResponse?,
    organizationID: String
) -> [ModelSelectorOption] {
    getModelOptionsFromModels(
        catalog?.models,
        catalog,
        providerInfoByIDFromDescriptors(catalog?.providers),
        organizationID
    )
}

/// `getModelOptionsFromModels`.
private func getModelOptionsFromModels(
    _ models: [ChatModel]?,
    _ catalog: OrganizationChatModelsResponse?,
    _ providerInfoByID: [String: ProviderInfo],
    _ organizationID: String
) -> [ModelSelectorOption] {
    guard let models, let catalog, !organizationID.isEmpty else {
        return []
    }

    let availableProviderIDs = Set(catalog.providers.filter(\.available).map(\.id))
    var options: [ModelSelectorOption] = []
    for model in filterModelsWithEnabledProvider(
        models.filter { $0.organizationID == organizationID },
        providerInfoByID
    ) {
        if !model.enabled {
            continue
        }

        let modelID = trimmed(model.id)
        let providerInfo = providerInfoByID[model.aiProviderID]
        let provider = trimmed(providerInfo?.provider ?? "").lowercased()
        let modelName = trimmed(model.model)
        if modelID.isEmpty
            || providerInfo == nil
            || !availableProviderIDs.contains(model.aiProviderID)
            || provider.isEmpty
            || modelName.isEmpty
        {
            continue
        }

        let name = trimmed(model.displayName)
        let displayName = name.isEmpty ? modelName : name
        options.append(ModelSelectorOption(
            id: modelID,
            provider: provider,
            providerID: model.aiProviderID,
            providerLabel: providerInfo?.displayName,
            providerIcon: providerInfo?.icon,
            model: modelName,
            displayName: displayName,
            contextLimit: model.contextLimit,
            reasoningEffortDefault: model.effortDefault,
            reasoningEfforts: model.selectableEfforts
        ))
    }

    return stableSort(options) { lhs, rhs in
        let providerCompare = localeCompare(lhs.providerLabel ?? lhs.provider, rhs.providerLabel ?? rhs.provider)
        if providerCompare != 0 {
            return providerCompare
        }
        return localeCompare(lhs.displayName, rhs.displayName)
    }
}

/// JavaScript `localeCompare` with no options, pinned to English so the order
/// matches the web instead of the device locale.
func localeCompare(_ lhs: String, _ rhs: String) -> Int {
    switch lhs.compare(rhs, options: [], range: nil, locale: Locale(identifier: "en")) {
    case .orderedAscending: -1
    case .orderedSame: 0
    case .orderedDescending: 1
    @unknown default: 0
    }
}

/// `Array.prototype.sort` is stable; Swift's is not, so keep original order on
/// ties.
private func stableSort<T>(_ items: [T], by areInIncreasingOrder: (T, T) -> Int) -> [T] {
    items.enumerated()
        .sorted { lhs, rhs in
            let order = areInIncreasingOrder(lhs.element, rhs.element)
            return order != 0 ? order < 0 : lhs.offset < rhs.offset
        }
        .map(\.element)
}

/// The model selector's placeholder state, mirroring
/// `getModelSelectorPlaceholder` and its "Select model" through "No models
/// configured" branches.
public enum ModelSelectorPlaceholder: Hashable, Sendable {
    case selectModel
    case loadingModels
    case configureAPIKeys
    case noModelsAvailable
    case noModelsConfigured
}

/// `getModelSelectorPlaceholder`.
public func modelSelectorPlaceholder(
    options: [ModelSelectorOption],
    isLoading: Bool,
    hasConfiguredModels: Bool,
    catalog: OrganizationChatModelsResponse?
) -> ModelSelectorPlaceholder {
    if !options.isEmpty {
        return .selectModel
    }
    if isLoading {
        return .loadingModels
    }
    if hasConfiguredModels {
        return hasUserFixableProviders(catalog) ? .configureAPIKeys : .noModelsAvailable
    }
    return .noModelsConfigured
}

private let effortScale = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

extension ChatModel {
    private var reasoningDisabled: Bool { modelConfig?["capabilities"]?["reasoning"] == .bool(false) }

    fileprivate var selectableEfforts: [String]? {
        guard !reasoningDisabled, let reasoningEfforts, !reasoningEfforts.isEmpty else { return nil }
        return reasoningEfforts
    }

    fileprivate var effortDefault: String? {
        guard selectableEfforts != nil else { return nil }
        // Older catalogs only carry the configured default, not the server's
        // effective default after applying provider capabilities.
        let value = defaultReasoningEffort ?? modelConfig?["reasoning_effort"]?["default"]?.stringValue ?? ""
        let level = trimmed(value)
        return level.isEmpty ? nil : level
    }

    public func resolvedSpawnEffort(_ requested: String?) -> String? {
        if let selectableEfforts {
            return pickReasoningEffort(requested, efforts: selectableEfforts, defaultValue: effortDefault)
        }
        // For legacy lookups without effective levels or defaults, honor the
        // configured default/max bounds.
        guard reasoningEfforts == nil, defaultReasoningEffort == nil, !reasoningDisabled,
              let bounds = modelConfig?["reasoning_effort"]?.objectValue else { return nil }
        func rank(_ level: String?) -> Int? {
            level.flatMap { effortScale.firstIndex(of: trimmed($0).lowercased()) }
        }
        guard let chosen = rank(requested) ?? rank(bounds["default"]?.stringValue) else { return nil }
        guard let maximum = bounds["max"], maximum != .null else { return effortScale[chosen] }
        guard let limit = rank(maximum.stringValue) else { return nil }
        return effortScale[min(chosen, limit)]
    }
}

/// `resolveReasoningEffort`: selectable levels are ordered lowest first.
public func pickReasoningEffort(_ value: String?, efforts: [String], defaultValue: String?) -> String? {
    guard !efforts.isEmpty else { return nil }
    if let value, let rank = effortScale.firstIndex(of: value) {
        return efforts.first { (effortScale.firstIndex(of: $0) ?? -1) >= rank } ?? efforts.last
    }
    if let defaultValue, efforts.contains(defaultValue) { return defaultValue }
    // Legacy catalogs may lack a usable default.
    return efforts.last
}

/// `formatReasoningEffort` (`modules/aiModels/helpers.ts:6-7`).
public func formatReasoningEffort(_ value: String) -> String {
    value.prefix(1).uppercased() + value.dropFirst()
}

/// `formatContextLimit` (`modules/aiModels/ModelSelector.tsx:71-82`).
public func formatContextLimit(_ tokens: Int) -> String {
    formatContextLimit(Double(tokens))
}

/// `formatContextLimit` (`modules/aiModels/ModelSelector.tsx:71-82`).
public func formatContextLimit(_ tokens: Double) -> String {
    let rounded = Int(clampingRounded: tokens)
    if rounded < 1_000 { return "\(rounded)" }
    let thousands = Int(clampingRounded: tokens / 1_000)
    if thousands < 1_000 { return "\(thousands)K" }
    let millions = tokens / 1_000_000
    return millions == millions.rounded() ? "\(Int(clampingRounded: millions))M" : String(format: "%.1fM", millions)
}

private func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}
