import AutomationsFeature
import SettingsFeature
import Testing
@testable import CoderApp

@MainActor
@Suite("Shell place")
struct ShellPlaceTests {
    typealias Tab = SignedInShell.TabID
    private let settings = SettingsNavigation()
    private let automation = AutomationRef(organizationID: "o", id: "a")

    @Test func settingsLieOverTheTabOnCompact() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.showsPanel = true
        place.openSettings(in: .compact)
        #expect(place.tab == .workspaces)
        #expect(place.showsSettings)
        #expect(!place.showsPanel)
        place.closeSettings()
        #expect(!place.showsSettings)
        #expect(place.tab == .workspaces)
    }

    @Test func settingsAreATabOnRegular() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.openSettings(in: .regular)
        #expect(place.tab == .settings)
        #expect(!place.showsSettings)
    }

    @Test func openSettingsStayWhenTheDuoOpensAndCloses() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.showsPanel = true
        place.openSettings(in: .compact)
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .settings)
        #expect(!place.showsSettings)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == start.tab)
        #expect(place.showsSettings == start.showsSettings)
        #expect(place.showsPanel == start.showsPanel)
    }

    @Test func settingsFromTheTopBarFoldToTheTabBefore() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.tab = .settings
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .workspaces)
        #expect(place.showsSettings)
    }

    @Test(arguments: [Tab.agents, .workspaces])
    func aLinkLeavesSettingsAndThePanel(tab: Tab) {
        var place = ShellPlace()
        place.openSettings(in: .compact)
        place.showsPanel = true
        place.show(tab)
        #expect(place.tab == tab)
        #expect(!place.showsSettings)
        #expect(!place.showsPanel)
    }

    @Test func thePanelClosesWhenTheDuoOpens() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.showsPanel = true
        place.fold(into: .regular, settings: settings)
        #expect(!place.showsPanel)
        #expect(place.tab == .workspaces)
        #expect(!place.showsSettings)
    }

    @Test func withoutAgentsSettingsCloseToWorkspaces() {
        var place = ShellPlace()
        place.openSettings(in: .regular)
        place.leaveAgents()
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .workspaces)
        #expect(place.showsSettings)
    }

    @Test func aProjectStaysOpenBothWays() {
        var place = ShellPlace()
        place.tab = .projects
        place.projects = [.project("p"), .chat("c")]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.agents == [.projects, .project("p"), .chat("c")])
        #expect(place.visibleChatID == "c")
        place.fold(into: .compact, settings: settings)
        #expect(place == start)
    }

    @Test func anAutomationStaysOpenBothWays() {
        var place = ShellPlace()
        place.tab = .automations
        place.automations = [.automation(automation), .chat("c")]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.agents == start.automations)
        place.fold(into: .compact, settings: settings)
        #expect(place == start)
    }

    @Test func aChatFromTheAutomationsListGoesBackThere() {
        var place = ShellPlace()
        place.tab = .automations
        place.automations = [.chat("c"), .chat("child")]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.agents == start.automations)
        place.fold(into: .compact, settings: settings)
        #expect(place == start)

        place.fold(into: .regular, settings: settings)
        place.agents = [.chat("other")]
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.agents == [.chat("other")])
    }

    @Test func theAutomationsListIsAPageOfSettingsOnRegular() {
        var place = ShellPlace()
        place.tab = .automations
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .settings)
        #expect(settings.regularRoute == .automations)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .automations)
        #expect(!place.showsSettings)
    }

    @Test func settingsAfterTheAutomationsListOpenOnTheirOwnPage() {
        var place = ShellPlace()
        place.tab = .automations
        place.fold(into: .regular, settings: settings)
        place.fold(into: .compact, settings: settings)
        place.show(.agents)
        place.openSettings(in: .compact)
        place.fold(into: .regular, settings: settings)
        #expect(settings.regularRoute == nil)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.showsSettings)
    }

    @Test func settingsOverTheAutomationsListStayBothWays() {
        var place = ShellPlace()
        place.tab = .automations
        place.openSettings(in: .compact)
        settings.compactPath = [.notifications]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .settings)
        #expect(settings.regularRoute == .notifications)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == start.tab)
        #expect(place.showsSettings)
        place.closeSettings()
        #expect(place.tab == .automations)
    }

    @Test func settingsOverAProjectStayBothWays() {
        var place = ShellPlace()
        place.tab = .projects
        place.projects = [.project("p")]
        place.openSettings(in: .compact)
        settings.compactPath = [.notifications]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .settings)
        #expect(settings.regularRoute == .notifications)
        place.fold(into: .compact, settings: settings)
        #expect(place == start)
        #expect(settings.compactPath == [.notifications])
    }

    @Test(arguments: [SignedInShell.AgentsRoute.project("p"), .chat("c")])
    func whatTheChatsOpenedStaysThere(route: SignedInShell.AgentsRoute) {
        var place = ShellPlace()
        place.agents = [route]
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.agents == [route])
    }

    @Test func eachTabKeepsItsChat() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.projects = [.project("p"), .chat("b")]
        #expect(place.visibleChatID == "a")
        place.show(.projects)
        #expect(place.visibleChatID == "b")
        place.openSettings(in: .compact)
        #expect(place.visibleChatID == nil)
        #expect(place.openChatIDs == ["a", "b"])
    }

    @Test func aGoneChatLeavesItsProjectOpen() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.projects = [.project("p"), .chat("b"), .chat("child")]
        place.automations = [.automation(automation), .chat("d")]
        place.leaveChats { $0 == "child" || $0 == "d" }
        #expect(place.agents == [.chat("a")])
        #expect(place.projects == [.project("p")])
        #expect(place.automations == [.automation(automation)])
    }
}
