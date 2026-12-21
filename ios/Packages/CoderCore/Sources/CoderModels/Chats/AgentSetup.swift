import Foundation

// The composer's setup notice: `AP/components/AgentSetupNotice.tsx` and the
// provider helpers of `AP/utils/modelOptions.ts:9-70` (docs/06 section 8.5).

/// `AIProvider`, the fields the setup notice reads from
/// `GET /api/v2/ai/providers`.
public struct AIProvider: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var name: String
    public var displayName: String
    public var enabled: Bool

    enum CodingKeys: String, CodingKey {
        case id, type, name
        case displayName = "display_name"
        case enabled
    }

    public init(id: String, type: String, name: String, displayName: String, enabled: Bool) {
        self.id = id
        self.type = type
        self.name = name
        self.displayName = displayName
        self.enabled = enabled
    }
}

/// `countConfiguredProviderConfigs` over `selectChatProviderConfigs`
/// (`queries/aiProviders.ts:29-46`), which marks every row's source
/// "database", so the source check always passes: enabled providers the
/// catalog reports available.
public func countConfiguredProviderConfigs(_ providers: [AIProvider]?, catalog: OrganizationChatModelsResponse?) -> Int {
    let available = Set((catalog?.providers ?? []).filter(\.available).map(\.id))
    return (providers ?? []).filter { $0.enabled && available.contains($0.id) }.count
}

/// `getUnsupportedProviderNames`: the configured providers Coder Agents
/// cannot use, only when no supported provider is enabled.
public func unsupportedProviderNames(_ catalog: OrganizationChatModelsResponse?) -> [String] {
    let unsupported = catalog?.unsupportedProviders ?? []
    let unsupportedTypes = Set(unsupported.map { normalizeProvider($0.provider) })
    let hasSupported = catalog?.providers.contains { $0.enabled && !unsupportedTypes.contains(normalizeProvider($0.type)) } ?? false
    guard !unsupported.isEmpty, !hasSupported else { return [] }
    return unsupported.map { provider in
        let name = provider.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? provider.provider.trimmingCharacters(in: .whitespacesAndNewlines) : name
    }
}

/// `normalizeProvider` (`modules/aiModels/helpers.ts:1-3`).
public func normalizeProvider(_ provider: String) -> String {
    provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

/// Which `AgentSetupNotice` branch shows above the composer.
public enum AgentSetupNotice: Hashable, Sendable {
    case aiGatewayDisabled
    case unsupportedProviders(names: [String], isAdmin: Bool)
    case modelsUnavailable
    /// An admin with no provider; `needsModel` adds "then add a model".
    case setUpProvider(needsModel: Bool)
    case setUpModel

    /// `shouldShowAgentSetupNotice` and the component's branches. Counts
    /// are nil until they load; a member never has a provider count.
    public static func resolve(
        isAdmin: Bool,
        providerCount: Int?,
        modelCount: Int?,
        unsupportedProviderNames: [String],
        aiGatewayDisabled: Bool
    ) -> AgentSetupNotice? {
        if aiGatewayDisabled { return .aiGatewayDisabled }
        let shows = isAdmin
            ? providerCount != nil && modelCount != nil && (providerCount == 0 || modelCount == 0)
            : modelCount == 0
        guard shows else { return nil }
        // A member's notice renders with both counts 0 (`AgentChatInput.tsx:1013-1020`).
        let hasProvider = isAdmin && (providerCount ?? 0) > 0
        let hasModel = isAdmin && (modelCount ?? 0) > 0
        if hasProvider && hasModel { return nil }
        if !unsupportedProviderNames.isEmpty {
            return .unsupportedProviders(names: unsupportedProviderNames, isAdmin: isAdmin)
        }
        guard isAdmin else { return .modelsUnavailable }
        return hasProvider ? .setUpModel : .setUpProvider(needsModel: !hasModel)
    }
}

/// `formatProviderList`: "A", "A and B", "A, B, and C".
public func formatProviderList(_ names: [String]) -> String {
    switch names.count {
    case 0: ""
    case 1: names[0]
    case 2: "\(names[0]) and \(names[1])"
    default: names.dropLast().joined(separator: ", ") + ", and " + names[names.count - 1]
    }
}

extension Entitlements {
    /// The web reads `ai-gateway-enabled` from the page's embedded metadata
    /// (`useAIGatewayEnabled`, default true), which a native client cannot
    /// see. The entitlements carry the same deployment value as the aibridge
    /// feature's `enabled`, but only while the license entitles it
    /// (`enterprise/coderd/coderd.go:1017`, `license.go:371-375, 909-915`);
    /// otherwise the gateway counts as enabled.
    public var isAIGatewayDisabled: Bool {
        guard let feature = features[FeatureName.aibridge.rawValue] else { return false }
        switch feature.entitlement {
        case .entitled, .gracePeriod: return !feature.enabled
        case .notEntitled, .unknown: return false
        }
    }
}
