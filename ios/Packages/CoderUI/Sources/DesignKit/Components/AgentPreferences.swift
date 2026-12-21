import SwiftUI

@MainActor
public protocol AgentPreferences: AnyObject, Sendable {
    var userID: String { get }
    var isDemo: Bool { get }
    var favoriteModelIDs: [String]? { get }
    var overviewSectionOrder: [String]? { get }
    var toast: CoderToast? { get set }
    var overviewToast: CoderToast? { get set }
    var canRetry: Bool { get }
    func loadIfNeeded()
    func retry()
    func toggleFavorite(_ id: String)
    func saveOverviewSectionOrder(_ ids: [String])
}

public extension EnvironmentValues {
    @Entry var agentPreferences: (any AgentPreferences)?
}
