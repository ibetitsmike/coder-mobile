import Testing
@testable import CoderApp

@Suite("Shell place")
struct ShellPlaceTests {
    typealias Tab = SignedInShell.TabID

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
        place.fold(into: .regular)
        #expect(place.tab == .settings)
        #expect(!place.showsSettings)
        place.fold(into: .compact)
        #expect(place.tab == start.tab)
        #expect(place.showsSettings == start.showsSettings)
        #expect(place.showsPanel == start.showsPanel)
    }

    @Test func settingsFromTheTopBarFoldToTheTabBefore() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.tab = .settings
        place.fold(into: .compact)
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
        place.fold(into: .regular)
        #expect(!place.showsPanel)
        #expect(place.tab == .workspaces)
        #expect(!place.showsSettings)
    }

    @Test func withoutAgentsSettingsCloseToWorkspaces() {
        var place = ShellPlace()
        place.openSettings(in: .regular)
        place.leaveAgents()
        place.fold(into: .compact)
        #expect(place.tab == .workspaces)
        #expect(place.showsSettings)
    }
}
