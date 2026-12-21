import Testing
@testable import SettingsFeature

@MainActor
@Suite("Settings navigation: the API keys link (ModelSelectorHelp.tsx:27-34)")
struct SettingsNavigationTests {
    @Test("Opens Secrets (API keys) on both layouts, replacing a deeper page")
    func opensSecrets() {
        let navigation = SettingsNavigation()
        navigation.compactPath = [.notifications, .voice]
        navigation.regularRoute = .voice
        navigation.openAPIKeys(sections: [.general, .secrets], defaultRoute: .agents(.general))
        #expect(navigation.compactPath == [.agents(.secrets)])
        #expect(navigation.regularRoute == .agents(.secrets))
    }

    @Test("A hidden Secrets section falls back to the Settings root")
    func hiddenSecrets() {
        let navigation = SettingsNavigation()
        navigation.compactPath = [.voice]
        navigation.openAPIKeys(sections: [.general, .skills], defaultRoute: .agents(.general))
        #expect(navigation.compactPath.isEmpty)
        #expect(navigation.regularRoute == .agents(.general))
    }
}
