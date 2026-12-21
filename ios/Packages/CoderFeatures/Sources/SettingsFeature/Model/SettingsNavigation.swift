import Observation

/// Where the Settings tab stands, so another screen can open a section:
/// the compact tab's stack and the regular layout's selected section.
@MainActor
@Observable
public final class SettingsNavigation {
    public var compactPath: [SettingsView.Route] = []
    public var regularRoute: SettingsView.Route?

    public init() {}

    /// "settings" in the API keys help (`ModelSelectorHelp.tsx:27-34`):
    /// "Secrets (API keys)" when the user sees that section, else the
    /// Settings root.
    public func openAPIKeys(sections: [AgentSettingsSection], defaultRoute: SettingsView.Route) {
        let route: SettingsView.Route? = sections.contains(.secrets) ? .agents(.secrets) : nil
        compactPath = route.map { [$0] } ?? []
        regularRoute = route ?? defaultRoute
    }
}
