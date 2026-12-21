import Foundation

/// `Entitlement`.
public enum Entitlement: WireEnum {
    case entitled
    case gracePeriod
    case notEntitled
    case unknown(String)

    public static let knownCases: [Entitlement] = [.entitled, .gracePeriod, .notEntitled]

    public var rawValue: String {
        switch self {
        case .entitled: "entitled"
        case .gracePeriod: "grace_period"
        case .notEntitled: "not_entitled"
        case .unknown(let value): value
        }
    }
}

/// The `FeatureName` values the app reads.
public enum FeatureName: String, Sendable {
    case aibridge
    case multipleOrganizations = "multiple_organizations"
    case agentRuntimeHours = "agent_runtime_hours"
    case controlSharedPorts = "control_shared_ports"
    case advancedTemplateScheduling = "advanced_template_scheduling"
}

/// `Feature`, the fields `getFeatureVisibility` and
/// `QueuedForCapacityCallout` read.
public struct Feature: Codable, Hashable, Sendable {
    public var entitlement: Entitlement
    public var enabled: Bool
    public var limit: Int64?
    public var actual: Int64?
    public var hardLimit: Int64?

    enum CodingKeys: String, CodingKey {
        case entitlement, enabled, limit, actual
        case hardLimit = "hard_limit"
    }

    public init(entitlement: Entitlement, enabled: Bool, limit: Int64? = nil, actual: Int64? = nil, hardLimit: Int64? = nil) {
        self.entitlement = entitlement
        self.enabled = enabled
        self.limit = limit
        self.actual = actual
        self.hardLimit = hardLimit
    }
}

/// `Entitlements`, the fields the app reads.
public struct Entitlements: Codable, Hashable, Sendable {
    public var features: [String: Feature]
    public var hasLicense: Bool

    enum CodingKeys: String, CodingKey {
        case features
        case hasLicense = "has_license"
    }

    public init(features: [String: Feature], hasLicense: Bool) {
        self.features = features
        self.hasLicense = hasLicense
    }

    /// What `getEntitlements` returns on a 404 (`api.ts:1915-1924`).
    public static let unlicensed = Entitlements(features: [:], hasLicense: false)

    /// `getFeatureVisibility` (`modules/dashboard/entitlements.ts:8-24`).
    /// JavaScript truthiness skips the limit check when either number is 0.
    public func isVisible(_ name: FeatureName) -> Bool {
        guard hasLicense, let feature = features[name.rawValue] else { return false }
        let entitled = feature.entitlement == .entitled || feature.entitlement == .gracePeriod
        var limitCompliant = true
        if let limit = feature.limit, limit != 0, let actual = feature.actual, actual != 0 {
            limitCompliant = limit >= actual
        }
        return entitled && limitCompliant && feature.enabled
    }

    /// The Agent Hours hard limit once usage has reached it
    /// (`QueuedForCapacityCallout.tsx:17-24`).
    public var reachedAgentHoursHardLimit: Int64? {
        guard let feature = features[FeatureName.agentRuntimeHours.rawValue], feature.enabled,
              let hardLimit = feature.hardLimit, let actual = feature.actual, actual >= hardLimit
        else { return nil }
        return hardLimit
    }
}
