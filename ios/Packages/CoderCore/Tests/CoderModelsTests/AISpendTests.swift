import Foundation
import Testing
@testable import CoderModels

private func stamp(_ value: String) -> Date { Timestamp(rfc3339: value)!.date }

/// `UserAISpendStatus` decoding and `site/src/utils/budget.test.ts`.
@Suite("AI spend")
struct AISpendTests {
    @Test("Decodes a spend status with no budget, as the local server reports it")
    func decodesUnlimited() throws {
        let json = #"{"user_id":"u","effective_group_id":"g","effective_budget":null,"period_start":"2026-11-01T00:00:00Z","period_end":"2026-12-01T00:00:00Z","current_spend_micros":1110709165}"#
        let status = try WireJSON.decoder.decode(UserAISpendStatus.self, from: Data(json.utf8))
        #expect(status.effectiveBudget == nil)
        #expect(status.currentSpendMicros == 1_110_709_165)
        #expect(status.periodEnd.rawValue == "2026-12-01T00:00:00Z")
    }

    @Test("Decodes a budget with its source; an unknown source is kept")
    func decodesBudget() throws {
        let json = #"{"user_id":"u","effective_group_id":null,"effective_budget":{"spend_limit_micros":50000000,"limit_source":"user_override"},"period_start":"2026-11-01T00:00:00Z","period_end":"2026-12-01T00:00:00Z","current_spend_micros":0}"#
        let status = try WireJSON.decoder.decode(UserAISpendStatus.self, from: Data(json.utf8))
        #expect(status.effectiveBudget == AIBudgetLimit(spendLimitMicros: 50_000_000, limitSource: .userOverride))
        #expect(status.effectiveGroupID == nil)
        #expect(AIBudgetLimitSource(rawValue: "team") == .unknown("team"))
    }

    @Test("Decodes a workspace quota")
    func decodesWorkspaceQuota() throws {
        let quota = try WireJSON.decoder.decode(WorkspaceQuota.self, from: Data(#"{"credits_consumed":12,"budget":20}"#.utf8))
        #expect(quota == WorkspaceQuota(creditsConsumed: 12, budget: 20))
    }

    @Test("Decodes the spend per organization; a missing organization_id or budget is nil")
    func decodesOrganizations() throws {
        let json = #"{"period_start":"2026-11-01T00:00:00Z","period_end":"2026-12-01T00:00:00Z","organization_id":null,"organizations":[{"organization":{"id":"o1","name":"coder","display_name":"","icon":""},"effective_group_id":"g","effective_budget":null,"current_spend_micros":3000000},{"organization":{"id":"o2","name":"labs","display_name":"Coder Labs","icon":"/emojis/1f9ea.png"},"effective_group_id":"g2","effective_budget":{"spend_limit_micros":10000000,"limit_source":"group"},"current_spend_micros":12000000}]}"#
        let status = try WireJSON.decoder.decode(UserOrganizationsAISpendStatus.self, from: Data(json.utf8))
        #expect(status.organizationID == nil)
        #expect(status.organizations.map(\.organization.title) == ["coder", "Coder Labs"])
        #expect(status.organizations[0].effectiveBudget == nil)
        #expect(status.organizations[1].effectiveBudget == AIBudgetLimit(spendLimitMicros: 10_000_000, limitSource: .group))
        #expect(status.organizations[1].currentSpendMicros == 12_000_000)
        #expect(status.periodEnd.rawValue == "2026-12-01T00:00:00Z")
    }

    @Test("The period end renders alone in UTC, the day spend resets")
    func periodEnd() {
        #expect(formatSpendPeriodEnd(stamp("2026-12-01T00:00:00Z")) == "December 1, 2026")
        #expect(formatSpendPeriodEnd(stamp("2027-01-01T00:00:00Z")) == "January 1, 2027")
    }

    @Test("The period renders in UTC with the year on the exclusive end")
    func periodLabel() {
        #expect(formatSpendPeriodLabel(start: stamp("2026-06-01T00:00:00Z"), end: stamp("2026-07-01T00:00:00Z")) == "June 1 - July 1, 2026")
        #expect(formatSpendPeriodLabel(start: stamp("2026-12-01T00:00:00Z"), end: stamp("2027-01-01T00:00:00Z")) == "December 1 - January 1, 2027")
    }

    @Test("Severity: warning from 85%, exceeded at the budget, a zero budget always, normal for bad input")
    func severity() {
        #expect(usageSeverity(used: 0, budget: 50) == .normal)
        #expect(usageSeverity(used: 42, budget: 50) == .normal)
        #expect(usageSeverity(used: 42.5, budget: 50) == .warning)
        #expect(usageSeverity(used: 46, budget: 50) == .warning)
        #expect(usageSeverity(used: 50, budget: 50) == .exceeded)
        #expect(usageSeverity(used: 75, budget: 50) == .exceeded)
        #expect(usageSeverity(used: 0, budget: 0) == .exceeded)
        #expect(usageSeverity(used: 5, budget: 0) == .exceeded)
        #expect(usageSeverity(used: .nan, budget: 50) == .normal)
        #expect(usageSeverity(used: 10, budget: .infinity) == .normal)
        #expect(usageSeverity(used: 10, budget: -50) == .normal)
    }

    @Test("The progress percentage clamps and handles zero and bad budgets")
    func progress() {
        #expect(usageProgressPercentage(used: 25, budget: 100) == 25)
        #expect(usageProgressPercentage(used: 125, budget: 100) == 100)
        #expect(usageProgressPercentage(used: -25, budget: 100) == 0)
        #expect(usageProgressPercentage(used: 0, budget: 0) == 100)
        #expect(usageProgressPercentage(used: 1, budget: 0) == 100)
        #expect(usageProgressPercentage(used: .nan, budget: 100) == 0)
        #expect(usageProgressPercentage(used: 1, budget: .infinity) == 0)
        #expect(usageProgressPercentage(used: 1, budget: -100) == 0)
        #expect(clampPercentage(-1) == 0)
        #expect(clampPercentage(50) == 50)
        #expect(clampPercentage(101) == 100)
        #expect(clampPercentage(.nan) == 0)
    }
}
