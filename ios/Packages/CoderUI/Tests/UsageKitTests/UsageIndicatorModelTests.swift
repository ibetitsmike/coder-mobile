import CoderModels
import DesignKit
import Foundation
import QueryCache
import Testing
@testable import UsageKit

private func spendStatus(spend: Int64, limit: Int64?) -> UserAISpendStatus {
    let budget: Any = limit.map { ["spend_limit_micros": $0, "limit_source": "group"] as [String: Any] } ?? NSNull()
    return decodeFixture(UserAISpendStatus.self, [
        "user_id": "me",
        "effective_group_id": "g",
        "effective_budget": budget,
        "period_start": "2026-11-01T00:00:00Z",
        "period_end": "2026-12-01T00:00:00Z",
        "current_spend_micros": spend,
    ])
}

private func organization(name: String = "coder", isDefault: Bool = true) -> Organization {
    decodeFixture(Organization.self, [
        "id": "6f1c2a0e-0000-4000-8000-0000000000a0", "name": name, "display_name": "Coder", "icon": "",
        "description": "", "created_at": "2026-06-01T00:00:00Z", "updated_at": "2026-06-01T00:00:00Z",
        "is_default": isDefault, "default_org_member_roles": [],
    ])
}

private func organizationSpend(_ id: String, name: String, spend: Int64, limit: Int64?) -> [String: Any] {
    let budget: Any = limit.map { ["spend_limit_micros": $0, "limit_source": "group"] as [String: Any] } ?? NSNull()
    return [
        "organization": ["id": id, "name": name, "display_name": "", "icon": ""],
        "effective_group_id": "g-\(id)", "effective_budget": budget, "current_spend_micros": spend,
    ]
}

/// Spend in `coder` (o1, $3 of $10), `labs` (o2, $12 of $10) and `open`
/// (o3, $3 unlimited) unless given.
private func organizationsSpend(
    organizationID: String? = "o2",
    _ organizations: [[String: Any]] = [
        organizationSpend("o1", name: "coder", spend: 3_000_000, limit: 10_000_000),
        organizationSpend("o2", name: "labs", spend: 12_000_000, limit: 10_000_000),
        organizationSpend("o3", name: "open", spend: 3_000_000, limit: nil),
    ]
) -> UserOrganizationsAISpendStatus {
    decodeFixture(UserOrganizationsAISpendStatus.self, [
        "period_start": "2026-11-01T00:00:00Z",
        "period_end": "2026-12-01T00:00:00Z",
        "organization_id": organizationID.map { $0 as Any } ?? NSNull(),
        "organizations": organizations,
    ])
}

/// The deployment behind the ring and the sleeps the model asks for.
private final class Deployment: @unchecked Sendable {
    private struct Failure: Error {}
    private let lock = NSLock()
    private let gatewayVisible: Bool
    private let failingFetch: Int
    private let organizations: [Organization]
    private let siteSpend: UserAISpendStatus
    private let organizationsSpend: UserOrganizationsAISpendStatus?
    private let organizationsFailingFetch: Int
    private let quotaFailingFetch: Int
    private let countFails: Bool
    private var quota: WorkspaceQuota
    private var fetches = 0
    private var organizationsFetches = 0
    private var quotaRequests: [String] = []
    private var countQueries: [String] = []
    private var sleeps: [Duration] = []
    private var releasedPolls = 0

    /// Spend fetches from number `failingFetch` on fail, organization spend
    /// fetches from `organizationsFailingFetch`, quota fetches from
    /// `quotaFailingFetch`. Without `organizationsSpend` the organizations
    /// endpoint fails, as on a server without it. Without a default
    /// organization the quota is never requested.
    init(
        gatewayVisible: Bool,
        failingFetch: Int = .max,
        siteSpend: UserAISpendStatus = spendStatus(spend: 12_400_000, limit: 50_000_000),
        organizationsSpend: UserOrganizationsAISpendStatus? = nil,
        organizationsFailingFetch: Int = .max,
        organizations: [Organization] = [],
        quota: WorkspaceQuota = WorkspaceQuota(creditsConsumed: 12, budget: 20),
        quotaFailingFetch: Int = .max,
        countFails: Bool = false
    ) {
        self.gatewayVisible = gatewayVisible
        self.failingFetch = failingFetch
        self.organizations = organizations
        self.siteSpend = siteSpend
        self.organizationsSpend = organizationsSpend
        self.organizationsFailingFetch = organizationsFailingFetch
        self.quota = quota
        self.quotaFailingFetch = quotaFailingFetch
        self.countFails = countFails
    }

    var spendFetches: Int { lock.withLock { fetches } }
    var organizationsSpendFetches: Int { lock.withLock { organizationsFetches } }
    var quotaFetches: [String] { lock.withLock { quotaRequests } }
    var countFetches: [String] { lock.withLock { countQueries } }
    var requestedSleeps: [Duration] { lock.withLock { sleeps } }
    func releasePoll() { lock.withLock { releasedPolls += 1 } }
    func set(quota: WorkspaceQuota) { lock.withLock { self.quota = quota } }

    private func takeReleasedPoll() -> Bool {
        lock.withLock {
            guard releasedPolls > 0 else { return false }
            releasedPolls -= 1
            return true
        }
    }

    var service: UsageIndicatorService {
        UsageIndicatorService(
            aiSpend: {
                let fetch = self.lock.withLock {
                    self.fetches += 1
                    return self.fetches
                }
                if fetch >= self.failingFetch { throw Failure() }
                return self.siteSpend
            },
            organizationsAISpend: {
                let fetch = self.lock.withLock {
                    self.organizationsFetches += 1
                    return self.organizationsFetches
                }
                guard let spend = self.organizationsSpend, fetch < self.organizationsFailingFetch else { throw Failure() }
                return spend
            },
            entitlements: {
                Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: self.gatewayVisible)], hasLicense: true)
            },
            organizations: { self.organizations },
            workspaceQuota: { organizationName, username in
                let (quota, fetch) = self.lock.withLock {
                    self.quotaRequests.append("\(organizationName)/\(username)")
                    return (self.quota, self.quotaRequests.count)
                }
                if fetch >= self.quotaFailingFetch { throw Failure() }
                return quota
            },
            workspaces: { q in
                self.lock.withLock { self.countQueries.append(q) }
                if self.countFails { throw Failure() }
                return WorkspacesResponse(workspaces: [], count: 3)
            }
        )
    }

    /// Settling waits pass quickly, a poll waits for `releasePoll()`, and the
    /// hidden gateway's wait lasts until the test cancels the task.
    func sleep(_ duration: Duration) async throws {
        lock.withLock { sleeps.append(duration) }
        switch duration {
        case .milliseconds(250):
            try await Task.sleep(for: .milliseconds(5))
        case .seconds(60):
            while !takeReleasedPoll() {
                try await Task.sleep(for: .milliseconds(5))
            }
        default:
            try await Task.sleep(for: .seconds(3600))
        }
    }
}

@Suite("AI spend section")
struct AISpendSectionTests {
    @Test("No effective budget shows no section")
    func unlimited() {
        #expect(aiSpendSection(spendStatus(spend: 1_110_709_165, limit: nil)) == nil)
    }

    @Test("Spend under the warning line reads as normal with the web strings")
    func normal() throws {
        let section = try #require(aiSpendSection(spendStatus(spend: 12_400_000, limit: 50_000_000)))
        #expect(abs(section.percent - 24.8) < 1e-9)
        #expect(section.severity == .normal)
        #expect(!section.isExceeded)
        #expect(section.title == "AI spend")
        #expect(section.detail == "$12.40 of $50.00 used")
        #expect(section.hoverLabel == "Spend $12.40")
        #expect(section.secondaryDetail == "November 1 - December 1, 2026")
        #expect(section.showsProgress)
    }

    @Test("Spend from 85% of the budget warns")
    func warning() throws {
        let section = try #require(aiSpendSection(spendStatus(spend: 45_000_000, limit: 50_000_000)))
        #expect(section.severity == .warning)
        #expect(abs(section.percent - 90) < 1e-9)
        #expect(!section.isExceeded)
    }

    @Test("Spend past the budget is exceeded and fills the ring")
    func exceeded() throws {
        let section = try #require(aiSpendSection(spendStatus(spend: 52_100_000, limit: 50_000_000)))
        #expect(section.severity == .exceeded)
        #expect(section.percent == 100)
        #expect(section.isExceeded)
        #expect(section.detail == "$52.10 of $50.00 used")
    }

    @Test("A zero budget is exhausted before any spend")
    func zeroBudget() throws {
        let section = try #require(aiSpendSection(spendStatus(spend: 0, limit: 0)))
        #expect(section.isExceeded)
        #expect(section.severity == .exceeded)
        #expect(section.percent == 100)
    }
}

@Suite("Menu spend")
struct UsageMenuSpendTests {
    private let site = spendStatus(spend: 12_400_000, limit: 50_000_000)

    @Test("Users in several organizations see the picked one, else organization_id's, else the first")
    func pickOrder() {
        let all = organizationsSpend()
        #expect(usageMenuSpend(siteWide: site, byOrganization: all, selectedOrganizationID: "o3")?.organizationSelection?.shown.organization.id == "o3")
        #expect(usageMenuSpend(siteWide: site, byOrganization: all, selectedOrganizationID: "gone")?.organizationSelection?.shown.organization.id == "o2")
        #expect(usageMenuSpend(siteWide: site, byOrganization: all, selectedOrganizationID: nil)?.organizationSelection?.shown.organization.id == "o2")
        let first = usageMenuSpend(siteWide: site, byOrganization: organizationsSpend(organizationID: nil), selectedOrganizationID: nil)
        #expect(first?.organizationSelection?.shown.organization.id == "o1")
        #expect(first?.organizationSelection?.organizations.count == 3)
        #expect(first?.spend == ViewedSpend(currentSpendMicros: 3_000_000, effectiveBudget: AIBudgetLimit(spendLimitMicros: 10_000_000, limitSource: .group)))
    }

    @Test("One organization, or a server without the endpoint, shows the site-wide spend")
    func siteWideFallback() {
        let one = organizationsSpend([organizationSpend("o1", name: "coder", spend: 1, limit: 2)])
        for byOrganization in [one, nil] {
            let menu = usageMenuSpend(siteWide: site, byOrganization: byOrganization, selectedOrganizationID: "o1")
            #expect(menu?.organizationSelection == nil)
            #expect(menu?.spend?.currentSpend == 12_400_000)
        }
        #expect(usageMenuSpend(siteWide: nil, byOrganization: one, selectedOrganizationID: nil) == nil)
    }

    @Test("A negative spend or limit reads as unavailable")
    func negative() {
        #expect(ViewedSpend(currentSpendMicros: -1, effectiveBudget: nil) == nil)
        #expect(ViewedSpend(currentSpendMicros: 1, effectiveBudget: AIBudgetLimit(spendLimitMicros: -1, limitSource: .group)) == nil)
        let all = organizationsSpend(organizationID: "o1", [
            organizationSpend("o1", name: "coder", spend: -5, limit: 10),
            organizationSpend("o2", name: "labs", spend: 1, limit: 10),
        ])
        let section = usageMenuSpend(siteWide: site, byOrganization: all, selectedOrganizationID: nil).flatMap(aiSpendSection)
        #expect(section?.detail == "AI spend unavailable")
        #expect(section?.percent == 0)
        #expect(section?.showsProgress == false)
        #expect(section?.secondaryDetail == nil)
    }

    @Test("An unlimited organization keeps an empty, normal ring with the amount used")
    func unlimitedOrganization() throws {
        let menu = try #require(usageMenuSpend(siteWide: site, byOrganization: organizationsSpend(), selectedOrganizationID: "o3"))
        let section = try #require(aiSpendSection(menu))
        #expect(section.percent == 0)
        #expect(!section.showsProgress)
        #expect(section.severity == .normal)
        #expect(section.detail == "$3.00 used · Unlimited")
        #expect(section.hoverLabel == "Spend $3.00")
        #expect(section.secondaryDetail == "November 1 - December 1, 2026")
        #expect(section.notice == nil)
    }

    @Test("An exceeded limit says until when requests pause, naming the organization when picked")
    func pauseNotice() throws {
        let organization = try #require(usageMenuSpend(siteWide: site, byOrganization: organizationsSpend(), selectedOrganizationID: nil).flatMap(aiSpendSection))
        #expect(organization.isExceeded)
        #expect(organization.detail == "$12.00 of $10.00 used")
        #expect(organization.notice == "AI requests in this organization are paused until December 1, 2026.")
        let siteWide = try #require(aiSpendSection(spendStatus(spend: 60_000_000, limit: 50_000_000)))
        #expect(siteWide.notice == "AI requests are paused until December 1, 2026.")
        #expect(aiSpendSection(site)?.notice == nil)
    }
}

@Suite("Workspace quota section")
struct WorkspaceQuotaSectionTests {
    @Test("No consumed credits, or no budget at all, shows no section")
    func hidden() {
        #expect(workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 0, budget: 20), workspaceCount: 3) == nil)
        #expect(workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 5, budget: -1), workspaceCount: 3) == nil)
    }

    @Test("Credits in use read with the workspace count and the web strings")
    func normal() throws {
        let section = try #require(workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 12, budget: 20), workspaceCount: 3))
        #expect(section.id == "workspace-quota")
        #expect(section.title == "Workspace quota")
        #expect(section.percent == 60)
        #expect(section.showsProgress)
        #expect(section.severity == .normal)
        #expect(section.detail == "3 workspaces using 12 of 20 credits")
        #expect(section.hoverLabel == "Workspaces 12/20")
        #expect(section.help == "Workspaces, stopped or running, may consume credits. Stop or delete unused ones to free quota.")
        #expect(section.secondaryDetail == nil)
        #expect(!section.isExceeded)
    }

    @Test("One workspace is singular; a missing or invalid count drops it")
    func count() {
        let quota = WorkspaceQuota(creditsConsumed: 12, budget: 20)
        #expect(workspaceQuotaSection(quota, workspaceCount: 1)?.detail == "1 workspace using 12 of 20 credits")
        #expect(workspaceQuotaSection(quota, workspaceCount: 0)?.detail == "0 workspaces using 12 of 20 credits")
        #expect(workspaceQuotaSection(quota, workspaceCount: nil)?.detail == "12 of 20 credits used")
        #expect(workspaceQuotaSection(quota, workspaceCount: -1)?.detail == "12 of 20 credits used")
    }

    @Test("A zero budget fills the ring, exceeded, and the hover omits it")
    func zeroBudget() throws {
        let section = try #require(workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 3, budget: 0), workspaceCount: 1))
        #expect(section.percent == 100)
        #expect(section.severity == .exceeded)
        #expect(section.hoverLabel == "Workspaces 3")
        #expect(!section.isExceeded)
    }

    @Test("Numbers group like Intl.NumberFormat en-US; 90% warns")
    func formatting() {
        let large = workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 1234, budget: 5000), workspaceCount: 1200)
        #expect(large?.detail == "1,200 workspaces using 1,234 of 5,000 credits")
        #expect(large?.hoverLabel == "Workspaces 1,234/5,000")
        #expect(workspaceQuotaSection(WorkspaceQuota(creditsConsumed: 18, budget: 20), workspaceCount: 3)?.severity == .warning)
    }
}

@MainActor
@Suite("Usage indicator model")
struct UsageIndicatorModelTests {
    private let cache = QueryCache()

    private func start(_ deployment: Deployment) -> (UsageIndicatorModel, Task<Void, Never>) {
        let model = UsageIndicatorModel(cache: cache, service: deployment.service, sleep: { try await deployment.sleep($0) })
        return (model, Task { await model.observe(username: "jordan") })
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test("Without the AI Gateway the spend is never fetched and the ring stays hidden")
    func gatewayHidden() async throws {
        let deployment = Deployment(gatewayVisible: false)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { deployment.requestedSleeps.contains(.seconds(3600)) }
        #expect(deployment.spendFetches == 0)
        #expect(model.sections.isEmpty)
    }

    @Test("A spend request that fails hides the ring")
    func spendFails() async throws {
        let deployment = Deployment(gatewayVisible: true, failingFetch: 1)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { cache.state(.meAISpend).error != nil }
        #expect(model.sections.isEmpty)
        #expect(model.sections.ringsLabel == "Usage")
    }

    @Test("A refresh that fails keeps the last spend and says it couldn't refresh")
    func refreshFails() async throws {
        let deployment = Deployment(gatewayVisible: true, failingFetch: 2)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { !model.sections.isEmpty }
        #expect(model.refreshError == nil)
        deployment.releasePoll()
        try await until { cache.state(.meAISpend).error != nil }
        #expect(model.sections.first?.detail == "$12.40 of $50.00 used")
        #expect(model.refreshError == "Couldn't refresh AI spend: Unknown error")
    }

    @Test("With the AI Gateway the spend shows and refreshes every minute")
    func polls() async throws {
        let deployment = Deployment(gatewayVisible: true)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { model.sections.map(\.id) == ["ai-spend"] }
        #expect(deployment.spendFetches == 1)
        #expect(deployment.requestedSleeps.contains(.seconds(60)))
        deployment.releasePoll()
        try await until { deployment.spendFetches == 2 }
        #expect(model.sections.ringsLabel == "AI spend")
    }

    @Test("Spend or a quota from its warning line on is near the limit", arguments: [
        (spend: 12_400_000, credits: 12, isNear: false),
        (spend: 42_500_000, credits: 12, isNear: true),
        (spend: 60_000_000, credits: 12, isNear: true),
        (spend: 12_400_000, credits: 18, isNear: true),
    ] as [(spend: Int64, credits: Int, isNear: Bool)])
    func nearLimit(spend: Int64, credits: Int, isNear: Bool) async throws {
        let deployment = Deployment(
            gatewayVisible: true, siteSpend: spendStatus(spend: spend, limit: 50_000_000),
            organizations: [organization()], quota: WorkspaceQuota(creditsConsumed: credits, budget: 20)
        )
        let (model, run) = start(deployment)
        defer { run.cancel() }
        #expect(!model.isNearLimit)
        try await until { model.sections.count == 2 }
        #expect(model.isNearLimit == isNear)
    }

    @Test("Without a default organization the quota is never requested")
    func quotaWithoutDefaultOrganization() async throws {
        let deployment = Deployment(gatewayVisible: false, organizations: [organization(isDefault: false)])
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { deployment.requestedSleeps.filter { $0 == .seconds(3600) }.count == 2 }
        #expect(deployment.quotaFetches.isEmpty)
        #expect(model.sections.isEmpty)
    }

    @Test("The quota shows with the workspace count and refreshes every minute without the gateway")
    func quotaPolls() async throws {
        let deployment = Deployment(gatewayVisible: false, organizations: [organization()])
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { model.sections.first?.detail == "3 workspaces using 12 of 20 credits" }
        #expect(deployment.quotaFetches == ["coder/jordan"])
        #expect(deployment.countFetches == ["owner:me organization:coder"])
        #expect(deployment.spendFetches == 0)
        #expect(model.sections.ringsLabel == "Workspace quota")
        deployment.releasePoll()
        try await until { deployment.quotaFetches.count == 2 }
    }

    @Test("The count is requested only once credits are consumed")
    func countFollowsUsage() async throws {
        let deployment = Deployment(gatewayVisible: false, organizations: [organization()], quota: WorkspaceQuota(creditsConsumed: 0, budget: 20))
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { cache.data(.workspaceQuota(organizationName: "coder", username: "jordan"), as: WorkspaceQuota.self) != nil }
        #expect(model.sections.isEmpty)
        #expect(deployment.countFetches.isEmpty)
        deployment.set(quota: WorkspaceQuota(creditsConsumed: 5, budget: 20))
        deployment.releasePoll()
        try await until { model.sections.first?.detail == "3 workspaces using 5 of 20 credits" }
        #expect(deployment.countFetches.count == 1)
    }

    @Test("A failed count leaves the credits alone in the detail")
    func countFails() async throws {
        let deployment = Deployment(gatewayVisible: false, organizations: [organization()], countFails: true)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { cache.state(.workspacesAll(q: "owner:me organization:coder")).error != nil }
        #expect(model.sections.first?.detail == "12 of 20 credits used")
    }

    @Test("A quota refresh that fails hides the section the last good quota drew")
    func quotaRefreshFails() async throws {
        let deployment = Deployment(gatewayVisible: false, organizations: [organization()], quotaFailingFetch: 2)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { !model.sections.isEmpty }
        deployment.releasePoll()
        let key = QueryKey.workspaceQuota(organizationName: "coder", username: "jordan")
        try await until { cache.state(key).error != nil }
        #expect(cache.data(key, as: WorkspaceQuota.self) != nil)
        #expect(model.sections.isEmpty)
    }

    @Test("A failed quota hides only its section; both sections keep the web order")
    func quotaFailsAndOrder() async throws {
        let failing = Deployment(gatewayVisible: true, organizations: [organization()], quotaFailingFetch: 1)
        let (failed, run) = start(failing)
        try await until { cache.state(.workspaceQuota(organizationName: "coder", username: "jordan")).error != nil && !failed.sections.isEmpty }
        #expect(failed.sections.map(\.id) == ["ai-spend"])
        run.cancel()

        let both = Deployment(gatewayVisible: true, organizations: [organization()])
        let other = UsageIndicatorModel(cache: QueryCache(), service: both.service, sleep: { try await both.sleep($0) })
        let second = Task { await other.observe(username: "jordan") }
        defer { second.cancel() }
        try await until { other.sections.count == 2 }
        #expect(other.sections.map(\.id) == ["ai-spend", "workspace-quota"])
        #expect(other.sections.ringsLabel == "Usage")
    }

    @Test("With several organizations the ring follows the picked one")
    func ringFollowsSelection() async throws {
        let deployment = Deployment(gatewayVisible: true, organizationsSpend: organizationsSpend())
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { model.menuSpend?.organizationSelection != nil }
        #expect(model.sections.first?.detail == "$12.00 of $10.00 used")
        #expect(model.sections.first?.severity == .exceeded)
        model.selectedOrganizationID = "o1"
        #expect(model.sections.first?.detail == "$3.00 of $10.00 used")
        model.selectedOrganizationID = "o3"
        #expect(model.sections.first?.percent == 0)
        #expect(model.sections.first?.severity == .normal)
        #expect(model.sections.first?.showsProgress == false)
        #expect(model.sections.first?.detail == "$3.00 used · Unlimited")
    }

    @Test("A failed organizations refresh warns beside the last organization spend")
    func organizationsRefreshFails() async throws {
        let deployment = Deployment(gatewayVisible: true, organizationsSpend: organizationsSpend(), organizationsFailingFetch: 2)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        try await until { model.menuSpend?.organizationSelection != nil }
        #expect(model.refreshError == nil)
        deployment.releasePoll()
        try await until { cache.state(.meOrganizationsAISpend).error != nil }
        #expect(model.menuSpend?.organizationSelection?.shown.organization.id == "o2")
        #expect(model.refreshError == "Couldn't refresh AI spend: Unknown error")
    }

    @Test("The Usage row reads the AI amount, Limit exceeded, the quota, then the unlimited amount")
    func summary() async throws {
        let limited = Deployment(gatewayVisible: true, organizations: [organization()])
        let (model, run) = start(limited)
        try await until { model.sections.count == 2 }
        #expect(model.summary == UsageSummary(text: "$12.4 / $50", isExceeded: false))
        run.cancel()

        let exceeded = Deployment(gatewayVisible: true, organizationsSpend: organizationsSpend())
        let other = UsageIndicatorModel(cache: QueryCache(), service: exceeded.service, sleep: { try await exceeded.sleep($0) })
        let second = Task { await other.observe(username: "jordan") }
        defer { second.cancel() }
        try await until { other.menuSpend?.organizationSelection != nil }
        #expect(other.summary == UsageSummary(text: "Limit exceeded", isExceeded: true))
        other.selectedOrganizationID = "o3"
        #expect(other.summary == UsageSummary(text: "$3 / Unlimited", isExceeded: false))

        let quotaOnly = Deployment(gatewayVisible: true, siteSpend: spendStatus(spend: 3_000_000, limit: nil), organizations: [organization()])
        let third = UsageIndicatorModel(cache: QueryCache(), service: quotaOnly.service, sleep: { try await quotaOnly.sleep($0) })
        let thirdRun = Task { await third.observe(username: "jordan") }
        defer { thirdRun.cancel() }
        try await until { third.quota != nil && third.menuSpend != nil }
        #expect(third.sections.map(\.id) == ["workspace-quota"])
        #expect(third.summary == UsageSummary(text: "12 / 20 credits", isExceeded: false))
    }

    @Test("Account panel rows cover limited, exceeded, unlimited, and empty states")
    func panelRows() async throws {
        let limited = Deployment(gatewayVisible: true, organizations: [organization()])
        let (model, run) = start(limited)
        try await until { model.panelRows.count == 2 }
        #expect(model.panelRows.map(\.id) == ["ai-spend", "workspace-quota"])
        #expect(model.panelRows.map(\.title) == ["AI spend", "Workspace quota"])
        #expect(model.panelRows.map(\.value) == ["$12.4 / $50", "12 / 20 credits"])
        #expect(model.panelRows.map(\.severity) == [.normal, .normal])
        #expect(abs(model.panelRows[0].percent - 24.8) < 1e-9)
        #expect(model.panelRows[1].percent == 60)
        run.cancel()
        let exceeded = Deployment(gatewayVisible: true, siteSpend: spendStatus(spend: 60_000_000, limit: 50_000_000))
        let other = UsageIndicatorModel(cache: QueryCache(), service: exceeded.service, sleep: { try await exceeded.sleep($0) })
        let second = Task { await other.observe(username: "jordan") }
        defer { second.cancel() }
        try await until { other.panelRows.count == 1 }
        #expect(other.panelRows[0].value == "$60 / $50")
        #expect(other.panelRows[0].severity == .exceeded)
        let unlimited = Deployment(gatewayVisible: true, siteSpend: spendStatus(spend: 3_000_000, limit: nil))
        let third = UsageIndicatorModel(cache: QueryCache(), service: unlimited.service, sleep: { try await unlimited.sleep($0) })
        let thirdRun = Task { await third.observe(username: "jordan") }
        defer { thirdRun.cancel() }
        try await until { third.panelRows.count == 1 }
        #expect(third.panelRows[0].value == "$3 / Unlimited")
        #expect(third.panelRows[0].percent == 0)
        #expect(third.sections.map(\.id).contains("ai-spend") == false)
        let empty = UsageIndicatorModel(cache: QueryCache(), service: limited.service)
        #expect(empty.panelRows.isEmpty)
    }

    @Test("Settings > Usage stays hidden until there is usage to show")
    func hasUsage() async throws {
        let deployment = Deployment(gatewayVisible: true)
        let (model, run) = start(deployment)
        defer { run.cancel() }
        #expect(!model.hasUsage)
        #expect(model.summary == nil)
        try await until { model.hasUsage }
        #expect(model.quota == nil)
    }

    @Test("Several observers share one set of polls, which stops with the last")
    func sharedPolling() async throws {
        let deployment = Deployment(gatewayVisible: true)
        let (model, first) = start(deployment)
        let second = Task { await model.observe(username: "jordan") }
        try await until { deployment.spendFetches == 1 && deployment.requestedSleeps.contains(.seconds(60)) }
        first.cancel()
        await first.value
        deployment.releasePoll()
        try await until { deployment.spendFetches == 2 }
        second.cancel()
        await second.value
        let polls = deployment.requestedSleeps.filter { $0 == .seconds(60) }.count
        deployment.releasePoll()
        try await Task.sleep(for: .milliseconds(50))
        #expect(deployment.spendFetches == 2)
        #expect(deployment.requestedSleeps.filter { $0 == .seconds(60) }.count == polls)
    }
}
