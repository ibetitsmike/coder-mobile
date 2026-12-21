#if DEBUG
import AgentsFeature
import CoderAPI
import CoderModels
import Foundation
import QueryCache
import UsageKit

/// The usage ring beside the account button and Settings > Usage, over an
/// AI spend sample in the November 2026 budget period and a workspace quota
/// sample.
@MainActor
enum UsageHarness {
    static let username = "jordan"

    /// The organizations the by-organization spend lists.
    enum Organizations {
        /// One organization, so the site-wide spend shows.
        case single
        /// Acme nearing its limit, Research past it and Sandbox unlimited.
        case multiple
        /// A server without the endpoint.
        case notFound
    }

    /// Without `spendMicros` the AI Gateway is off; without `quota` no
    /// credits are consumed. `refreshFails` fails every spend refresh after
    /// the first fetch, one second in.
    static func model(
        spendMicros: Int64? = nil,
        limitMicros: Int64 = 50_000_000,
        quota: WorkspaceQuota? = nil,
        workspaceCount: Int = 3,
        organizations: Organizations = .single,
        refreshFails: Bool = false
    ) -> UsageIndicatorModel {
        let status = AgentsHarness.decode(UserAISpendStatus.self, [
            "user_id": AgentsHarness.userID,
            "effective_group_id": "4b1d2c0e-0000-4000-8000-0000000000a1",
            "effective_budget": ["spend_limit_micros": limitMicros, "limit_source": "group"],
            "period_start": "2026-11-01T00:00:00Z",
            "period_end": "2026-12-01T00:00:00Z",
            "current_spend_micros": spendMicros ?? 0,
        ])
        let byOrganization = organizationsSpend(organizations, spendMicros: spendMicros ?? 0, limitMicros: limitMicros)
        let organization = AgentsHarness.decode(Organization.self, [
            "id": AgentsHarness.organizationID, "name": "coder", "display_name": "Coder", "icon": "", "description": "",
            "created_at": "2026-06-01T00:00:00Z", "updated_at": "2026-06-01T00:00:00Z", "is_default": true,
            "default_org_member_roles": [],
        ])
        let fetches = Fetches()
        let failure = APIError.http(status: 500, response: APIErrorResponse(message: "Internal error fetching AI spend."), body: nil)
        return UsageIndicatorModel(
            cache: QueryCache(),
            service: UsageIndicatorService(
                aiSpend: {
                    if refreshFails, fetches.next("site") > 1 { throw failure }
                    return status
                },
                organizationsAISpend: {
                    guard let byOrganization else {
                        throw APIError.http(status: 404, response: APIErrorResponse(message: "Route not found."), body: nil)
                    }
                    if refreshFails, fetches.next("organizations") > 1 { throw failure }
                    return byOrganization
                },
                entitlements: {
                    Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: spendMicros != nil)], hasLicense: true)
                },
                organizations: { [organization] },
                workspaceQuota: { _, _ in quota ?? WorkspaceQuota(creditsConsumed: 0, budget: 0) },
                workspaces: { _ in WorkspacesResponse(workspaces: [], count: workspaceCount) }
            ),
            sleep: { duration in
                try await Task.sleep(for: refreshFails && duration == .seconds(60) ? .seconds(1) : duration)
            }
        )
    }

    private static func organizationsSpend(_ organizations: Organizations, spendMicros: Int64, limitMicros: Int64) -> UserOrganizationsAISpendStatus? {
        func entry(_ id: String, _ name: String, _ displayName: String, spend: Int64, limit: Int64?) -> [String: Any] {
            [
                "organization": ["id": id, "name": name, "display_name": displayName, "icon": ""],
                "effective_group_id": id,
                "effective_budget": limit.map { ["spend_limit_micros": $0, "limit_source": "group"] as [String: Any] } ?? NSNull(),
                "current_spend_micros": spend,
            ]
        }
        if organizations == .notFound { return nil }
        let entries: [[String: Any]] = switch organizations {
        case .notFound: []
        case .single:
            [entry(AgentsHarness.organizationID, "coder", "Coder", spend: spendMicros, limit: limitMicros)]
        case .multiple:
            [
                entry(AgentsHarness.organizationID, "acme", "Acme", spend: 48_000_000, limit: 50_000_000),
                entry("6f1c2a0e-0000-4000-8000-0000000000b2", "research", "Research", spend: 52_100_000, limit: 50_000_000),
                entry("6f1c2a0e-0000-4000-8000-0000000000b3", "sandbox", "Sandbox", spend: 3_000_000, limit: nil),
            ]
        }
        return AgentsHarness.decode(UserOrganizationsAISpendStatus.self, [
            "period_start": "2026-11-01T00:00:00Z",
            "period_end": "2026-12-01T00:00:00Z",
            "organization_id": AgentsHarness.organizationID,
            "organizations": entries,
        ])
    }

    private final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]

        func next(_ key: String) -> Int {
            lock.withLock {
                counts[key, default: 0] += 1
                return counts[key]!
            }
        }
    }
}
#endif
