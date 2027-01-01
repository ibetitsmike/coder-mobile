import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// The requests behind the usage ring (docs/07 section 3.12).
public struct UsageIndicatorService: Sendable {
    public var aiSpend: @Sendable () async throws -> UserAISpendStatus
    public var organizationsAISpend: @Sendable () async throws -> UserOrganizationsAISpendStatus
    public var entitlements: @Sendable () async throws -> Entitlements
    public var organizations: @Sendable () async throws -> [Organization]
    public var workspaceQuota: @Sendable (_ organizationName: String, _ username: String) async throws -> WorkspaceQuota
    public var workspaces: @Sendable (_ q: String) async throws -> WorkspacesResponse

    public init(
        aiSpend: @escaping @Sendable () async throws -> UserAISpendStatus,
        organizationsAISpend: @escaping @Sendable () async throws -> UserOrganizationsAISpendStatus,
        entitlements: @escaping @Sendable () async throws -> Entitlements,
        organizations: @escaping @Sendable () async throws -> [Organization],
        workspaceQuota: @escaping @Sendable (_ organizationName: String, _ username: String) async throws -> WorkspaceQuota,
        workspaces: @escaping @Sendable (_ q: String) async throws -> WorkspacesResponse
    ) {
        self.aiSpend = aiSpend
        self.organizationsAISpend = organizationsAISpend
        self.entitlements = entitlements
        self.organizations = organizations
        self.workspaceQuota = workspaceQuota
        self.workspaces = workspaces
    }

    public static func live(client: APIClient) -> UsageIndicatorService {
        UsageIndicatorService(
            aiSpend: { try await client.send(API.getUserAISpend()) },
            organizationsAISpend: { try await client.send(API.getUserOrganizationsAISpend()) },
            entitlements: { try await client.getEntitlements() },
            organizations: { try await client.send(API.getOrganizations()) },
            workspaceQuota: { try await client.send(API.getWorkspaceQuota(organizationName: $0, username: $1)) },
            workspaces: { try await client.send(API.getWorkspaces(q: $0, limit: 0)) }
        )
    }
}

/// One section of the usage menu (`UsageSectionData`,
/// `UsageIndicator.tsx:36-47`).
public struct UsageSection: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// SF Symbol for the ring.
    public var icon: String
    public var percent: Double
    /// False without a limit: the menu then shows no percent or bar, so
    /// an unlimited spend does not read as 0% of one.
    public var showsProgress: Bool
    public var severity: UsageSeverity
    public var hoverLabel: String
    public var detail: String
    public var isExceeded: Bool
    /// "AI requests are paused until …", under the detail once exceeded.
    public var notice: String?
    public var secondaryDetail: String?
    /// `tooltip`, behind the section's info button.
    public var help: String?
}

extension [UsageSection] {
    /// `triggerAriaLabel` (`UsageIndicator.tsx:156-157`).
    public var ringsLabel: String {
        count == 1 ? self[0].title : L10n.string("usage.title")
    }

    public var ringsValue: String {
        if count == 1 {
            return "\(Int(self[0].percent.rounded()))%"
        }
        return map { "\($0.title) \(Int($0.percent.rounded()))%" }.joined(separator: ", ")
    }
}

/// AI spend and its limit in micros (`ViewedSpend`, `viewedSpend.ts:14-19`).
/// A nil limit is unlimited.
public struct ViewedSpend: Hashable, Sendable {
    public var currentSpend: Int64
    public var spendLimit: Int64?

    /// `toViewedSpend`: nil when the server sent a negative spend or limit.
    public init?(currentSpendMicros: Int64, effectiveBudget: AIBudgetLimit?) {
        let limit = effectiveBudget?.spendLimitMicros
        if currentSpendMicros < 0 || (limit ?? 0) < 0 { return nil }
        currentSpend = currentSpendMicros
        spendLimit = limit
    }

    /// `getSpendSeverity`: unlimited spend is normal.
    public var severity: UsageSeverity {
        guard let spendLimit else { return .normal }
        return usageSeverity(used: Double(currentSpend), budget: Double(spendLimit))
    }

    public var isExceeded: Bool { severity == .exceeded }
}

extension UserOrganizationAISpend {
    public var viewedSpend: ViewedSpend? {
        ViewedSpend(currentSpendMicros: currentSpendMicros, effectiveBudget: effectiveBudget)
    }
}

/// The spend the usage menus show and the period it covers
/// (`UserMenuSpend`, `viewedSpend.ts:41-50`).
public struct UsageMenuSpend: Hashable, Sendable {
    public struct OrganizationSelection: Hashable, Sendable {
        public var organizations: [UserOrganizationAISpend]
        public var shown: UserOrganizationAISpend
    }

    /// Set only for users in more than one organization.
    public var organizationSelection: OrganizationSelection?
    /// Nil when the server sent a negative spend or limit.
    public var spend: ViewedSpend?
    public var periodStart: Date
    public var periodEnd: Date

    /// "AI requests [in this organization] are paused until {date}." while
    /// the limit is exceeded (`UserDropdownAISpend.tsx:50-59`).
    public var pauseNotice: String? {
        guard spend?.isExceeded == true else { return nil }
        let key = organizationSelection == nil ? "usage.aiSpend.paused" : "usage.aiSpend.paused.organization"
        return L10n.format(key, formatSpendPeriodEnd(periodEnd))
    }
}

/// `getUserMenuSpend` (`viewedSpend.ts:52-81`): users in more than one
/// organization see the selected one, else the `organization_id` entry,
/// else the first. Everyone else, and a server without the organizations
/// endpoint, sees the site-wide spend.
public func usageMenuSpend(
    siteWide: UserAISpendStatus?,
    byOrganization: UserOrganizationsAISpendStatus?,
    selectedOrganizationID: String?
) -> UsageMenuSpend? {
    if let byOrganization, byOrganization.organizations.count > 1 {
        let organizations = byOrganization.organizations
        func find(_ id: String?) -> UserOrganizationAISpend? {
            organizations.first { $0.organization.id == id }
        }
        let shown = find(selectedOrganizationID) ?? find(byOrganization.organizationID) ?? organizations[0]
        return UsageMenuSpend(
            organizationSelection: .init(organizations: organizations, shown: shown),
            spend: shown.viewedSpend,
            periodStart: byOrganization.periodStart.date,
            periodEnd: byOrganization.periodEnd.date
        )
    }
    guard let siteWide else { return nil }
    return UsageMenuSpend(
        spend: ViewedSpend(currentSpendMicros: siteWide.currentSpendMicros, effectiveBudget: siteWide.effectiveBudget),
        periodStart: siteWide.periodStart.date,
        periodEnd: siteWide.periodEnd.date
    )
}

/// The "AI spend" section (`UsageIndicator.tsx:77-115`). Without a limit
/// there is none, as on the web, unless the user picks an organization:
/// then an unlimited or unreadable spend keeps an empty ring, so the menu
/// that switches organizations stays reachable.
public func aiSpendSection(_ menu: UsageMenuSpend) -> UsageSection? {
    let period = formatSpendPeriodLabel(start: menu.periodStart, end: menu.periodEnd)
    guard let spend = menu.spend, let limit = spend.spendLimit else {
        guard menu.organizationSelection != nil else { return nil }
        let detail = menu.spend.map { L10n.format("usage.aiSpend.unlimited", formatCostMicros($0.currentSpend)) }
        return UsageSection(
            id: "ai-spend",
            title: L10n.string("usage.aiSpend.title"),
            icon: "dollarsign",
            percent: 0,
            showsProgress: false,
            severity: .normal,
            hoverLabel: menu.spend.map { L10n.format("usage.aiSpend.hover", formatCostMicros($0.currentSpend)) } ?? L10n.string("usage.aiSpend.unavailable"),
            detail: detail ?? L10n.string("usage.aiSpend.unavailable"),
            isExceeded: false,
            notice: nil,
            secondaryDetail: detail == nil ? nil : period,
            help: nil
        )
    }
    let used = spend.currentSpend
    return UsageSection(
        id: "ai-spend",
        title: L10n.string("usage.aiSpend.title"),
        icon: "dollarsign",
        percent: usageProgressPercentage(used: Double(used), budget: Double(limit)),
        showsProgress: true,
        severity: spend.severity,
        hoverLabel: L10n.format("usage.aiSpend.hover", formatCostMicros(used)),
        detail: L10n.format("usage.aiSpend.detail", formatCostMicros(used), formatCostMicros(limit)),
        isExceeded: spend.isExceeded,
        notice: menu.pauseNotice,
        secondaryDetail: period,
        help: nil
    )
}

/// The site-wide "AI spend" section.
public func aiSpendSection(_ status: UserAISpendStatus) -> UsageSection? {
    usageMenuSpend(siteWide: status, byOrganization: nil, selectedOrganizationID: nil).flatMap(aiSpendSection)
}

/// The "Workspace quota" section, or nil while no credits are consumed
/// (`UsageIndicator.tsx:66-67`, `:117-144`). A missing count leaves the
/// detail without it (`getWorkspaceCount`, `:328-333`).
public func workspaceQuotaSection(_ quota: WorkspaceQuota, workspaceCount: Int?) -> UsageSection? {
    guard quota.budget >= 0, quota.creditsConsumed > 0 else { return nil }
    let consumed = formatUsageNumber(quota.creditsConsumed)
    let budget = formatUsageNumber(quota.budget)
    let detail: String = if let count = workspaceCount, count >= 0 {
        L10n.format(count == 1 ? "usage.quota.detail.one" : "usage.quota.detail.other", formatUsageNumber(count), consumed, budget)
    } else {
        L10n.format("usage.quota.detail", consumed, budget)
    }
    return UsageSection(
        id: "workspace-quota",
        title: L10n.string("usage.quota.title"),
        icon: "server.rack",
        percent: usageProgressPercentage(used: Double(quota.creditsConsumed), budget: Double(quota.budget)),
        showsProgress: true,
        severity: usageSeverity(used: Double(quota.creditsConsumed), budget: Double(quota.budget)),
        hoverLabel: quota.budget > 0 ? L10n.format("usage.quota.hover", consumed, budget) : L10n.format("usage.quota.hoverNoBudget", consumed),
        detail: detail,
        isExceeded: false,
        notice: nil,
        secondaryDetail: nil,
        help: L10n.string("usage.quota.help")
    )
}

/// `Intl.NumberFormat("en-US")` (`UsageIndicator.tsx:49`).
private func formatUsageNumber(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: "en_US")))
}

/// The Settings > Usage row's trailing value.
public struct UsageSummary: Hashable, Sendable {
    public var text: String
    /// Draws the text in the destructive color.
    public var isExceeded: Bool
}

public struct UsagePanelRow: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let percent: Double
    public let severity: UsageSeverity
}

/// The usage ring beside the account button (`UsageIndicator.tsx`), on the
/// regular layout only, and Settings > Usage on every layout (DECISIONS
/// P1). With more than one organization both show the picked
/// organization's spend, as the web user menu does (`UserDropdown.tsx`).
@MainActor
@Observable
public final class UsageIndicatorModel {
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let service: UsageIndicatorService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    private var username = ""
    @ObservationIgnored private var observers = 0
    @ObservationIgnored private var polling: Task<Void, Never>?

    public init(
        cache: QueryCache,
        service: UsageIndicatorService,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.cache = cache
        self.service = service
        self.sleep = sleep
    }

    /// Empty hides the ring (`UsageIndicator.tsx:146-148`).
    public var sections: [UsageSection] {
        [spendSection, quotaSection].compactMap { $0 }
    }

    /// The organization whose spend the menus show, for the session. Nil,
    /// or an organization no longer listed, falls back as `usageMenuSpend`
    /// describes.
    public var selectedOrganizationID: String?

    /// What the ring's menu and Settings > Usage show for AI spend. A failed
    /// refresh keeps the last spend (`UserDropdown.tsx:49-51`).
    public var menuSpend: UsageMenuSpend? {
        guard cache.isFeatureVisible(.aibridge) else { return nil }
        return usageMenuSpend(
            siteWide: cache.data(.meAISpend, as: UserAISpendStatus.self),
            byOrganization: cache.data(.meOrganizationsAISpend, as: UserOrganizationsAISpendStatus.self),
            selectedOrganizationID: selectedOrganizationID
        )
    }

    /// "Couldn't refresh AI spend: …" beside the last spend: the
    /// organizations request's error while it picks the spend, else the
    /// site-wide one's (`UserDropdown.tsx:57-59`, `:114-119`).
    public var refreshError: String? {
        guard let menuSpend else { return nil }
        let key: QueryKey = menuSpend.organizationSelection == nil ? .meAISpend : .meOrganizationsAISpend
        guard let error = cache.state(key).error else { return nil }
        return L10n.format("usage.aiSpend.refreshFailed", errorMessage(error, fallback: L10n.string("usage.unknownError")))
    }

    /// The workspace quota section, for Settings > Usage.
    public var quota: UsageSection? { quotaSection }

    /// Settings > Account > Usage shows only while there is something to
    /// show (DECISIONS P1).
    public var hasUsage: Bool { menuSpend != nil || quotaSection != nil }

    /// AI spend or the workspace quota is near or over its limit.
    public var isNearLimit: Bool { sections.contains { $0.severity != .normal } }

    /// The account panel's rows (DECISIONS O19): only to read, and AI spend also without a limit.
    public var panelRows: [UsagePanelRow] {
        var rows: [UsagePanelRow] = []
        if let spend = menuSpend?.spend {
            let limit = spend.spendLimit
            rows.append(UsagePanelRow(
                id: "ai-spend",
                title: L10n.string("usage.aiSpend.title"),
                value: limit.map { L10n.format("usage.summary.spend", formatBudgetUSD(spend.currentSpend), formatBudgetUSD($0)) }
                    ?? L10n.format("usage.summary.unlimited", formatBudgetUSD(spend.currentSpend)),
                percent: limit.map { usageProgressPercentage(used: Double(spend.currentSpend), budget: Double($0)) } ?? 0,
                severity: limit == nil ? .normal : spend.severity
            ))
        }
        if let quota = quotaData, let section = quotaSection {
            rows.append(UsagePanelRow(
                id: "workspace-quota",
                title: L10n.string("usage.quota.title"),
                value: quotaSummary(quota),
                percent: section.percent,
                severity: section.severity
            ))
        }
        return rows
    }

    /// The Usage row's trailing value (DECISIONS O4): the AI amount, "Limit
    /// exceeded", or without an AI limit the quota.
    public var summary: UsageSummary? {
        if let spend = menuSpend?.spend, let limit = spend.spendLimit {
            if spend.isExceeded { return UsageSummary(text: L10n.string("usage.limitExceeded"), isExceeded: true) }
            return UsageSummary(text: L10n.format("usage.summary.spend", formatBudgetUSD(spend.currentSpend), formatBudgetUSD(limit)), isExceeded: false)
        }
        if let quota = quotaData {
            return UsageSummary(text: quotaSummary(quota), isExceeded: false)
        }
        if let spend = menuSpend?.spend {
            return UsageSummary(text: L10n.format("usage.summary.unlimited", formatBudgetUSD(spend.currentSpend)), isExceeded: false)
        }
        return nil
    }

    private func quotaSummary(_ quota: WorkspaceQuota) -> String {
        let consumed = formatUsageNumber(quota.creditsConsumed)
        return quota.budget > 0
            ? L10n.format("usage.summary.quota", consumed, formatUsageNumber(quota.budget))
            : L10n.format("usage.summary.quotaNoBudget", consumed)
    }

    private var spendSection: UsageSection? {
        menuSpend.flatMap(aiSpendSection)
    }

    private var quotaData: WorkspaceQuota? {
        guard quotaSection != nil, let organizationName, let key = quotaKey(organizationName) else { return nil }
        return cache.data(key, as: WorkspaceQuota.self)
    }

    private var quotaSection: UsageSection? {
        guard let organizationName,
              let key = quotaKey(organizationName),
              cache.state(key).error == nil,
              let quota = cache.data(key, as: WorkspaceQuota.self)
        else { return nil }
        let countKey = Self.countKey(organizationName)
        let count = cache.state(countKey).error == nil ? cache.data(countKey, as: WorkspacesResponse.self)?.count : nil
        return workspaceQuotaSection(quota, workspaceCount: count)
    }

    /// `getDefaultOrganizationName` (`useDashboard.ts:15-17`): nil while the
    /// organizations load, empty without a default one.
    private var organizationName: String? {
        cache.data(.organizations, as: [Organization].self).map { $0.first(where: \.isDefault)?.name ?? "" }
    }

    /// The quota query runs once the organization and username are known
    /// (`UsageIndicator.tsx:61-65`).
    private func quotaKey(_ organizationName: String) -> QueryKey? {
        guard !organizationName.isEmpty, !username.isEmpty else { return nil }
        return .workspaceQuota(organizationName: organizationName, username: username)
    }

    /// The workspace count beside the credits (`UsageIndicator.tsx:68-74`).
    private static func countQuery(_ organizationName: String) -> String {
        "owner:me organization:\(organizationName)"
    }

    private static func countKey(_ organizationName: String) -> QueryKey {
        .workspacesAll(q: countQuery(organizationName))
    }

    /// Keeps the spend and the workspace quota observed and polled every
    /// 60 s while the ring, the Settings row or Settings > Usage is on
    /// screen. Callers share one set of polls; the last to leave stops it.
    public func observe(username: String) async {
        observers += 1
        if observers == 1 {
            self.username = username
            polling = Task { await self.observeAll() }
        }
        await waitUntilCancelled()
        observers -= 1
        if observers == 0, let polling {
            self.polling = nil
            polling.cancel()
            await polling.value
        }
    }

    private func observeAll() async {
        await withDiscardingTaskGroup { group in
            group.addTask { await self.observeSpend() }
            group.addTask { await self.observeQuota() }
        }
    }

    /// The spend only once the entitlements show the AI Gateway (`meAISpend`
    /// and `meOrganizationsAISpend`, `queries/users.ts:166-190`).
    private func observeSpend() async {
        let service = service
        cache.observe(QueryDefinition(key: .entitlements) { try await service.entitlements() })
        defer { cache.release(.entitlements) }
        guard await waitUntil({ $0.areEntitlementsSettled }), cache.isFeatureVisible(.aibridge) else {
            return await idle()
        }
        cache.observe(QueryDefinition(key: .meAISpend, fetch: service.aiSpend))
        cache.observe(QueryDefinition(key: .meOrganizationsAISpend, fetch: service.organizationsAISpend))
        defer {
            cache.release(.meAISpend)
            cache.release(.meOrganizationsAISpend)
        }
        await poll([.meAISpend, .meOrganizationsAISpend]) {}
    }

    /// The quota, and the workspace count while credits are consumed
    /// (`UsageIndicator.tsx:61-74`).
    private func observeQuota() async {
        let service = service
        cache.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        defer { cache.release(.organizations) }
        guard await waitUntil({ $0.data(.organizations, as: [Organization].self) != nil || $0.state(.organizations).error != nil }),
              let organizationName,
              let key = quotaKey(organizationName)
        else { return await idle() }
        let username = username
        cache.observe(QueryDefinition(key: key) { try await service.workspaceQuota(organizationName, username) })
        defer { cache.release(key) }
        let countQuery = Self.countQuery(organizationName)
        let countKey = Self.countKey(organizationName)
        var observesCount = false
        defer { if observesCount { cache.release(countKey) } }
        let syncCount = { [cache] in
            let quota = cache.data(key, as: WorkspaceQuota.self)
            let hasUsage = quota.map { $0.budget >= 0 && $0.creditsConsumed > 0 } ?? false
            if hasUsage, !observesCount {
                cache.observe(QueryDefinition(key: countKey) { try await service.workspaces(countQuery) })
                observesCount = true
            } else if !hasUsage, observesCount {
                cache.release(countKey)
                observesCount = false
            }
        }
        guard await waitUntil({ $0.data(key, as: WorkspaceQuota.self) != nil || $0.state(key).error != nil }) else { return }
        syncCount()
        await poll([key], after: syncCount)
    }

    /// False when cancelled first.
    private func waitUntil(_ condition: (QueryCache) -> Bool) async -> Bool {
        while !condition(cache) {
            do { try await sleep(.milliseconds(250)) } catch { return false }
        }
        return true
    }

    private func poll(_ keys: [QueryKey], after refetched: () -> Void) async {
        while true {
            do { try await sleep(.seconds(60)) } catch { return }
            if Task.isCancelled { return }
            await withDiscardingTaskGroup { group in
                for key in keys { group.addTask { await self.cache.refetch(key) } }
            }
            refetched()
        }
    }

    private func idle() async {
        while !Task.isCancelled {
            do { try await sleep(.seconds(3600)) } catch { return }
        }
    }
}
