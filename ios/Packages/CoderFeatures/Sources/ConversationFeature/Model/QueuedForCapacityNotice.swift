import CoderModels

/// What `QueuedForCapacityCallout` (`AP/components/ChatConversation/QueuedForCapacityCallout.tsx:12-79`)
/// says about a chat the server queued for capacity.
public struct QueuedForCapacityNotice: Equatable, Sendable {
    public enum Limit: Equatable, Sendable {
        case community
        case license
        /// The Agent Hours hard limit, in hours.
        case agentHours(Int64)
    }

    public enum Action: Equatable, Sendable {
        case learnMore
        /// A licence admin on a licensed deployment.
        case contactSales
        /// A licence admin without a licence.
        case startTrial
    }

    public var limit: Limit
    public var action: Action

    public init(limit: Limit, action: Action) {
        self.limit = limit
        self.action = action
    }

    /// `canManageLicenses` is `permissions.viewAllLicenses`.
    public init(entitlements: Entitlements, canManageLicenses: Bool) {
        if let hardLimit = entitlements.reachedAgentHoursHardLimit {
            limit = .agentHours(hardLimit)
        } else {
            limit = entitlements.hasLicense ? .license : .community
        }
        if canManageLicenses {
            action = entitlements.hasLicense ? .contactSales : .startTrial
        } else {
            action = .learnMore
        }
    }
}
