import Foundation

/// `AIBudgetLimitSource` (`typesGenerated.ts`, codersdk/aibridge.go).
public enum AIBudgetLimitSource: WireEnum {
    case group
    case userOverride
    case unknown(String)

    public static let knownCases: [AIBudgetLimitSource] = [.group, .userOverride]

    public var rawValue: String {
        switch self {
        case .group: "group"
        case .userOverride: "user_override"
        case .unknown(let value): value
        }
    }
}

/// `AIBudgetLimit`: an AI spend limit and the tier that produced it.
public struct AIBudgetLimit: Codable, Hashable, Sendable {
    public var spendLimitMicros: Int64
    public var limitSource: AIBudgetLimitSource

    public init(spendLimitMicros: Int64, limitSource: AIBudgetLimitSource) {
        self.spendLimitMicros = spendLimitMicros
        self.limitSource = limitSource
    }

    enum CodingKeys: String, CodingKey {
        case spendLimitMicros = "spend_limit_micros"
        case limitSource = "limit_source"
    }
}

/// `UserAISpendStatus` (`UserAIBudgetSummary` and `AISpendPeriodWindow`):
/// the user's AI spend in the active budget period. A nil budget leaves the
/// spend unlimited.
public struct UserAISpendStatus: Codable, Hashable, Sendable {
    public var userID: String
    public var effectiveGroupID: String?
    public var effectiveBudget: AIBudgetLimit?
    /// Inclusive.
    public var periodStart: Timestamp
    /// Exclusive.
    public var periodEnd: Timestamp
    public var currentSpendMicros: Int64

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case effectiveGroupID = "effective_group_id"
        case effectiveBudget = "effective_budget"
        case periodStart = "period_start"
        case periodEnd = "period_end"
        case currentSpendMicros = "current_spend_micros"
    }
}

/// `MinimalOrganization` (`typesGenerated.ts`, codersdk/organizations.go).
public struct MinimalOrganization: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var displayName: String
    public var icon: String

    /// `orgName` (`UserDropdownOrgSelect.tsx:22`).
    public var title: String { displayName.isEmpty ? name : displayName }

    enum CodingKeys: String, CodingKey {
        case id, name, icon
        case displayName = "display_name"
    }
}

/// `UserOrganizationAISpend` (`AISpendBudgetStatus` and the organization):
/// the user's spend inside one organization. A nil budget leaves the spend
/// there unlimited.
public struct UserOrganizationAISpend: Codable, Hashable, Sendable {
    public var organization: MinimalOrganization
    public var effectiveGroupID: String
    public var effectiveBudget: AIBudgetLimit?
    public var currentSpendMicros: Int64

    enum CodingKeys: String, CodingKey {
        case organization
        case effectiveGroupID = "effective_group_id"
        case effectiveBudget = "effective_budget"
        case currentSpendMicros = "current_spend_micros"
    }
}

/// `UserOrganizationsAISpendStatus`: the user's spend in each organization
/// the caller can read, ordered by organization name.
public struct UserOrganizationsAISpendStatus: Codable, Hashable, Sendable {
    /// Inclusive.
    public var periodStart: Timestamp
    /// Exclusive.
    public var periodEnd: Timestamp
    /// The organization of the site-wide effective group; nil when none
    /// resolves or it is not in `organizations`.
    public var organizationID: String?
    public var organizations: [UserOrganizationAISpend]

    enum CodingKeys: String, CodingKey {
        case periodStart = "period_start"
        case periodEnd = "period_end"
        case organizationID = "organization_id"
        case organizations
    }
}

// Port of site/src/utils/budget.ts.

/// `UsageSeverity`.
public enum UsageSeverity: Hashable, Sendable {
    case normal
    case warning
    case exceeded
}

/// `getSeverity`: warning from 85% of the budget, exceeded at or past it. A
/// budget of 0 is exceeded even with no usage, because AI Gateway blocks
/// requests once spend reaches the limit.
public func usageSeverity(used: Double, budget: Double) -> UsageSeverity {
    guard used.isFinite, budget.isFinite, budget >= 0 else { return .normal }
    if used >= budget { return .exceeded }
    return used / budget >= 0.85 ? .warning : .normal
}

/// `usageProgressPercentage`: a budget of 0 is full, matching
/// `usageSeverity`.
public func usageProgressPercentage(used: Double, budget: Double) -> Double {
    guard used.isFinite, budget.isFinite, budget >= 0 else { return 0 }
    if budget == 0 { return 100 }
    return clampPercentage(used / budget * 100)
}

/// `clampPercentage`.
public func clampPercentage(_ percent: Double) -> Double {
    guard percent.isFinite else { return 0 }
    return min(max(percent, 0), 100)
}

/// `formatSpendPeriodLabel`: the window in UTC, such as
/// "June 1 - July 1, 2026", with the exclusive end shown as is.
public func formatSpendPeriodLabel(start: Date, end: Date) -> String {
    "\(formatUTC(start, "\(month: .wide) \(day: .defaultDigits)")) - \(formatSpendPeriodEnd(end))"
}

/// `formatSpendPeriodEnd`: the exclusive end in UTC, such as "July 1, 2026",
/// the day spend resets.
public func formatSpendPeriodEnd(_ end: Date) -> String {
    formatUTC(end, "\(month: .wide) \(day: .defaultDigits), \(year: .defaultDigits)")
}

private func formatUTC(_ date: Date, _ format: Date.FormatString) -> String {
    let utc = TimeZone(identifier: "UTC")!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return date.formatted(Date.VerbatimFormatStyle(format: format, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc, calendar: calendar))
}
