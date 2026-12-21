import Foundation

// Port of AP/utils/compactionTriggers.ts, shared by the compaction settings
// page and the composer's context popover.

/// One trigger: a percent of a context window (`CompactionTrigger`).
public struct CompactionTrigger: Equatable, Sendable {
    /// `compactionDisabledThresholdPercent`.
    public static let disabledThresholdPercent = 100
    /// `compactionOverrideWindowPercent`, mirroring chatd
    /// compactionOverrideWindowPercent.
    public static let overrideWindowPercent = 80

    public var thresholdPercent: Int
    public var contextLimit: Int

    public init(thresholdPercent: Int, contextLimit: Int) {
        self.thresholdPercent = thresholdPercent
        self.contextLimit = contextLimit
    }

    public var isEnabled: Bool {
        thresholdPercent >= 0 && thresholdPercent < Self.disabledThresholdPercent && contextLimit > 0
    }

    public var point: Double { Self.triggerPoint(self) }

    public static func triggerPoint(_ trigger: CompactionTrigger) -> Double {
        Double(trigger.contextLimit) * Double(trigger.thresholdPercent) / 100
    }
}

public struct OrganizationCompactionTrigger: Equatable, Sendable {
    public var model: ChatModel
    public var trigger: CompactionTrigger
    public var pointTokens: Double

    public init(model: ChatModel, trigger: CompactionTrigger, pointTokens: Double) {
        self.model = model
        self.trigger = trigger
        self.pointTokens = pointTokens
    }
}

public enum CompactionTriggerSource: Equatable, Sendable {
    case chat, organization
}

/// A disabled organization trigger yields chat, a disabled chat trigger
/// yields organization, otherwise the lower token point binds with ties to
/// chat (`bindingCompactionTriggerSource`).
public func bindingCompactionTriggerSource(
    chat: CompactionTrigger,
    organization: CompactionTrigger
) -> CompactionTriggerSource {
    if !organization.isEnabled { return .chat }
    if !chat.isEnabled { return .organization }
    return organization.point < chat.point ? .organization : .chat
}

/// Nil when neither trigger is enabled (`bindingCompactionTriggerPoint`).
public func bindingCompactionTriggerPoint(
    chat: CompactionTrigger,
    organization: OrganizationCompactionTrigger?
) -> Double? {
    if let organization, bindingCompactionTriggerSource(chat: chat, organization: organization.trigger) == .organization {
        return organization.pointTokens
    }
    return chat.isEnabled ? chat.point : nil
}

/// A point past the window fires no trigger inside it; a point at the
/// window stays reachable (`isCompactionPointBeyondWindow`).
public func isCompactionPointBeyondWindow(_ point: Double, _ contextLimit: Int) -> Bool {
    contextLimit > 0 && point > Double(contextLimit)
}

/// `compactionPointAsPercent`.
public func compactionPointAsPercent(_ point: Double, _ contextLimit: Int) -> Double? {
    contextLimit > 0 && point.isFinite ? point / Double(contextLimit) * 100 : nil
}

/// `formatCompactionPercent`: en-US, at most one fraction digit.
public func formatCompactionPercent(_ percent: Double) -> String {
    percent.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en-US")))
}

/// "viewer" drops an override whose provider the current user cannot use, as
/// chatd does per user; "organization" keeps it.
public enum CompactionTriggerScope: Sendable {
    case viewer, organization
}

/// `resolveOrganizationCompactionTrigger`: 80% of the override model's
/// window. Override models that are disabled or whose provider is disabled
/// fall back to the chat model on the backend.
public func resolveOrganizationCompactionTrigger(
    modelConfigID: String?,
    models: [ChatModel],
    providerInfoByID: [String: ProviderInfo],
    scope: CompactionTriggerScope = .viewer
) -> OrganizationCompactionTrigger? {
    guard let model = filterModelsWithEnabledProvider(models, providerInfoByID).first(where: { $0.id == modelConfigID }),
          model.enabled
    else { return nil }
    if scope == .viewer, providerInfoByID[model.aiProviderID]?.available == false {
        return nil
    }
    let trigger = CompactionTrigger(
        thresholdPercent: CompactionTrigger.overrideWindowPercent,
        contextLimit: model.contextLimit
    )
    return OrganizationCompactionTrigger(model: model, trigger: trigger, pointTokens: trigger.point)
}

/// `compactionOverrideModelConfigID`.
public func compactionOverrideModelConfigID(_ data: ChatModelOverridesResponse?) -> String? {
    data?.overrides.first { $0.context == .compaction }?.modelConfigID
}

/// `ResolvedCompactionThreshold`: the chat's own threshold, or the token
/// point of a binding organization override.
public enum ResolvedCompactionThreshold: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case user, model
    }

    /// `organizationOverrideNotLoaded`: the overrides never loaded, so a
    /// binding organization override may exist that this does not reflect.
    case chat(percent: Int, source: Source, organizationOverrideNotLoaded: Bool)
    case organization(pointTokens: Double)
}

/// `resolveChatCompactionThreshold`. An initial overrides failure keeps the
/// chat threshold but flags it; a failed background refetch keeps using the
/// cached overrides.
public func resolveChatCompactionThreshold(
    modelID: String,
    userThresholds: [UserChatCompactionThreshold]?,
    models: [ChatModel]?,
    providerInfoByID: [String: ProviderInfo],
    overrides: ChatModelOverridesResponse?,
    overridesFailed: Bool
) -> ResolvedCompactionThreshold? {
    guard let models, let config = models.first(where: { $0.id == modelID }) else { return nil }
    let userOverride = userThresholds?.first { $0.modelConfigID == modelID }
    let thresholdPercent = userOverride?.thresholdPercent ?? config.compressionThreshold
    let organizationTrigger = resolveOrganizationCompactionTrigger(
        modelConfigID: compactionOverrideModelConfigID(overrides),
        models: models,
        providerInfoByID: providerInfoByID
    )
    if let organizationTrigger,
       bindingCompactionTriggerSource(
           chat: CompactionTrigger(thresholdPercent: thresholdPercent, contextLimit: config.contextLimit),
           organization: organizationTrigger.trigger
       ) == .organization {
        return .organization(pointTokens: organizationTrigger.pointTokens)
    }
    return .chat(
        percent: thresholdPercent,
        source: userOverride == nil ? .model : .user,
        organizationOverrideNotLoaded: overridesFailed && overrides == nil
    )
}

/// `compactionThresholdPercent`: nil when compaction is off or outside the
/// displayed window.
public func compactionThresholdPercent(_ compaction: ResolvedCompactionThreshold, contextLimit: Int) -> Double? {
    switch compaction {
    case .organization(let pointTokens):
        if isCompactionPointBeyondWindow(pointTokens, contextLimit) { return nil }
        return compactionPointAsPercent(pointTokens, contextLimit)
    case .chat(let percent, _, _):
        return percent < CompactionTrigger.disabledThresholdPercent ? Double(percent) : nil
    }
}
