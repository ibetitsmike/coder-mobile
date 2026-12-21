import Foundation

/// `WorkspaceQuota` (`typesGenerated.ts`, codersdk/workspacequota.go): the
/// credits a member's workspaces consume against their quota budget.
public struct WorkspaceQuota: Codable, Hashable, Sendable {
    public var creditsConsumed: Int
    public var budget: Int

    public init(creditsConsumed: Int, budget: Int) {
        self.creditsConsumed = creditsConsumed
        self.budget = budget
    }

    enum CodingKeys: String, CodingKey {
        case creditsConsumed = "credits_consumed"
        case budget
    }
}
