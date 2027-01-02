import AutomationsFeature
import DesignKit
import SettingsFeature
import Testing
@testable import CoderApp

@MainActor
@Suite("Shell place")
struct ShellPlaceTests {
    typealias Tab = SignedInShell.TabID
    private let settings = SettingsNavigation()
    private let workspace = SignedInShell.WorkspaceRoute(owner: "me", name: "dev")
    private let automation = AutomationRef(organizationID: "o", id: "a")

    /// From the panel's Overview. The chat's models stay, and with them the panel's tab and page.
    @Test(arguments: [ShellLayout.regular, .compact])
    func aPageOpenedFromAChatLeadsBackToIt(layout: ShellLayout) {
        for page in [SignedInShell.AgentsRoute.project("p"), .workspace(workspace)] {
            var place = ShellPlace()
            place.show(.projects)
            place.projects = [.project("q"), .chat("c")]
            place.open(page, over: "c")
            #expect(place.visibleChatID == nil)
            #expect(place.openChatIDs == ["c"])
            place.fold(into: layout, settings: settings)
            #expect(place.tab == .projects)
            #expect(place.path == [.project("q"), .chat("c"), page])
            place.projects.removeLast()
            #expect(place.visibleChatID == "c")
        }
    }

    @Test func aWorkspaceOverAGoneChatLeadsToTheList() {
        var place = ShellPlace()
        place.agents = [.chat("c")]
        place.open(.workspace(workspace), over: "c")
        place.leaveChats { $0 == "c" }
        #expect(place.agents == [.workspace(workspace)])
        place.leaveWorkspace(workspace)
        #expect(place.agents.isEmpty)
    }

    @Test func backToTheChatIsInTheColumnWhileItsWorkspaceShows() {
        var place = ShellPlace()
        place.show(.projects)
        place.projects = [.project("q"), .chat("c")]
        #expect(!place.hasWorkspaceOverChat)
        place.open(.workspace(workspace), over: "c")
        // Another list can stand beside it.
        place.showList(.automations)
        #expect(place.hasWorkspaceOverChat)
        place.fold(into: .compact, settings: settings)
        place.fold(into: .regular, settings: settings)
        #expect(place.hasWorkspaceOverChat)
        place.leaveWorkspaceOverChat()
        #expect(place.path == [.project("q"), .chat("c")])
        #expect(!place.hasWorkspaceOverChat)
        place.leaveWorkspaceOverChat()
        #expect(place.visibleChatID == "c")
    }

    /// A number key on the open place then must not scroll or close what a tap could not reach.
    @Test func aPageOrSettingsHidesThePhonesBarButNotAnAutomationInItsTab() {
        var place = ShellPlace()
        #expect(!place.hidesBar)
        place.openSettings(in: .compact)
        #expect(place.hidesBar)
        place.closeSettings()
        for page in [SignedInShell.AgentsRoute.chat("c"), .project("p"), .workspace(workspace), .automation(automation)] {
            place.show(.agents)
            place.agents = [page]
            #expect(place.hidesBar)
            place.show(.automations)
            place.automations = [page]
            #expect(place.hidesBar == !page.isAutomation)
        }
        place.automations = [.automation(automation), .chat("c")]
        #expect(place.hidesBar)
        place.show(.workspaces)
        #expect(!place.hidesBar)
    }

    @Test func escapeLeavesAPageOverAnotherButNeverAChat() {
        var place = ShellPlace()
        place.show(.projects)
        place.projects = [.project("p")]
        #expect(!place.canGoBack && !place.escapeGoesBack)
        place.projects.append(.chat("c"))
        #expect(place.canGoBack && !place.escapeGoesBack)
        for page in [SignedInShell.AgentsRoute.workspace(workspace), .project("q"), .automation(automation)] {
            place.open(page, over: "c")
            #expect(place.canGoBack && place.escapeGoesBack)
            place.goBack()
            #expect(place.path == [.project("p"), .chat("c")])
        }
        place.goBack()
        place.goBack()
        #expect(place.path == [.project("p")])
        place.show(.settings)
        #expect(!place.canGoBack)
    }

    @Test func aProjectUnderItsOwnPageIsNotLeft() {
        func opened() -> ShellPlace {
            var place = ShellPlace()
            place.show(.agents)
            place.agents = [.chat("c")]
            place.open(.project("p"), over: "c")
            place.setCovered(.project("p"), true)
            return place
        }
        var place = opened()
        #expect(place.isCovered && !place.canGoBack && !place.escapeGoesBack)
        place.goBack()
        #expect(place.path == [.chat("c"), .project("p")])
        place.setCovered(.project("p"), false)
        #expect(place.escapeGoesBack && place.coversLeft == 0)
        place.goBack()
        #expect(place.path == [.chat("c")])

        // Left through a link, the list, a deleted chat or a deleted project. The next visit starts clean.
        let ways: [(inout ShellPlace) -> Void] = [
            { $0.agents = [.chat("d")] },
            { $0.show(.workspaces); $0.closeHiddenPages() },
            { $0.leaveChats { $0 == "c" }; $0.agents = [] },
            { $0.leaveProject("p") },
        ]
        for leave in ways {
            var place = opened()
            leave(&place)
            #expect(place.coversLeft == 1)
            place.show(.agents)
            place.agents = [.chat("c"), .project("p")]
            #expect(!place.isCovered && place.escapeGoesBack)
        }
        // Another page over the covered one goes back as usual.
        place = opened()
        place.agents.append(.chat("d"))
        #expect(place.canGoBack)
    }

    @Test func otherPagesKeepTheirOwnWayBack() {
        var place = ShellPlace()
        for page in [SignedInShell.AgentsRoute.project("p"), .automation(automation), .chat("d")] {
            place.agents = [.chat("c"), page]
            #expect(!place.hasWorkspaceOverChat)
        }
        place.agents = [.chat("c"), .workspace(workspace)]
        place.openSettings(in: .regular)
        #expect(!place.hasWorkspaceOverChat)
    }

    @Test func aWorkspaceOverAGoneChatHasNoWayBackToIt() {
        for below in [[], [.project("p")]] as [[SignedInShell.AgentsRoute]] {
            var place = ShellPlace()
            place.agents = below + [.chat("c"), .workspace(workspace)]
            place.leaveChats { $0 == "c" }
            #expect(place.agents == below + [.workspace(workspace)])
            #expect(!place.hasWorkspaceOverChat)
            place.leaveWorkspaceOverChat()
            #expect(place.agents == below + [.workspace(workspace)])
        }
    }

    @Test(arguments: [
        [.chat("a"), .project("p")],
        [.chat("a"), .project("p"), .chat("b"), .project("q")],
    ] as [[SignedInShell.AgentsRoute]])
    func aChatOpenedAgainIsInTheStackOnce(path: [SignedInShell.AgentsRoute]) {
        var place = ShellPlace()
        place.agents = path
        place.openChat("a", in: \.agents)
        #expect(place.agents == [.chat("a")])
        place.openChat("c", in: \.agents)
        #expect(place.agents == [.chat("a"), .chat("c")])
    }

    @Test(arguments: [ShellLayout.regular, .compact])
    func aNewChatOpensOverItsProjectInTheStackOnScreen(layout: ShellLayout) {
        let stacks: [(Tab, ShellPlace.Stack, [SignedInShell.AgentsRoute])] = [
            (.agents, \.agents, [.chat("a"), .project("p")]),
            (.projects, \.projects, [.project("p")]),
            (.automations, \.automations, [.automation(automation), .chat("a"), .project("p")]),
        ]
        for (tab, stack, path) in stacks {
            var place = ShellPlace()
            place.show(tab)
            place[keyPath: stack] = path
            // Another list can stand beside the page.
            if layout == .regular { place.showList(.workspaces) }
            let isOverAnother = place.openChat("new", overProject: "other")
            #expect(!isOverAnother)
            let isOverIts = place.openChat("new", overProject: "p")
            #expect(isOverIts)
            #expect(place.path == path + [.chat("new")])
        }
    }

    @Test func aPageOverAChatTakesNoTyping() {
        var place = ShellPlace()
        #expect(place.showsMessageField)
        place.agents = [.chat("c")]
        #expect(place.showsMessageField)
        place.open(.workspace(workspace), over: "c")
        #expect(!place.showsMessageField)
    }

    @Test func aDeletedProjectLeavesTheChatThatOpenedIt() {
        var place = ShellPlace()
        place.agents = [.chat("c"), .project("p")]
        place.projects = [.project("p"), .chat("c"), .project("p")]
        place.leaveProject("p")
        #expect(place.agents == [.chat("c")])
        #expect(place.projects == [.chat("c")])
    }

    @Test func anotherRowTakesThePlaceOfTheWorkspaceAndItsChat() {
        var place = ShellPlace()
        place.agents = [.chat("c")]
        place.open(.workspace(workspace), over: "c")
        place.show(.agents)
        place.agents = [.chat("d")]
        place.open(.workspace(workspace), over: "c")
        #expect(place.agents == [.chat("d")])
    }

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

    @Test func settingsTakeThePlaceOfTheTabOnRegular() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.openSettings(in: .regular)
        #expect(place.tab == .settings)
        #expect(!place.showsSettings)
    }

    @Test func openSettingsStayWhenTheDuoOpensAndCloses() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.openSettings(in: .compact)
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .settings)
        #expect(!place.showsSettings)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == start.tab)
        #expect(place.showsSettings == start.showsSettings)
    }

    @Test func settingsOpenedOnRegularFoldToTheTabBefore() {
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

    @Test func thePanelStaysOpenBothWays() {
        var place = ShellPlace()
        place.tab = .workspaces
        place.showsPanel = true
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place == start)
        place.fold(into: .compact, settings: settings)
        #expect(place == start)
    }

    @Test func withoutAgentsSettingsCloseToWorkspaces() {
        var place = ShellPlace()
        place.openSettings(in: .regular)
        place.leaveAgents()
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .workspaces)
        #expect(place.showsSettings)
    }

    @Test(arguments: [Tab.agents, .projects, .automations, .settings])
    func withoutAutomationsTheirPageGoes(list: Tab) {
        var place = ShellPlace()
        place.show(.automations)
        place.automations = [.automation(automation)]
        if list == .settings { place.openSettings(in: .regular) } else { place.showList(list) }
        place.leaveAutomations()
        #expect(place.tab == (list == .automations ? .agents : list))
        #expect(place.detail == place.tab)
        #expect(place.automations.isEmpty)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == (list == .projects ? .projects : .agents))
    }

    @Test func anAutomationLiesOverItsProject() {
        var place = ShellPlace()
        place.show(.projects)
        place.projects = [.project("p"), .automation(automation)]
        place.showList(.agents)
        place.closeHiddenPages()
        #expect(place.path == [.project("p"), .automation(automation)])
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .projects)
        #expect(place.path == [.project("p"), .automation(automation)])
        place.leaveAutomations()
        #expect(place.tab == .projects)
        #expect(place.path == [.project("p")])
    }

    @Test(arguments: [Tab.agents, .projects, .automations, .workspaces])
    func everyTabKeepsItsPagesBothWays(tab: Tab) {
        var place = ShellPlace()
        place.tab = tab
        place.agents = [.chat("a")]
        place.projects = [.project("p"), .chat("b")]
        place.automations = [.automation(automation), .chat("c")]
        let start = place
        place.fold(into: .regular, settings: settings)
        #expect(place == start)
        place.fold(into: .compact, settings: settings)
        #expect(place == start)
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
        #expect(place.tab == start.tab)
        #expect(place.showsSettings)
        #expect(place.projects == start.projects)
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

    @Test func anotherListLeavesTheOpenPageAlone() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.showList(.projects)
        #expect(place.tab == .projects)
        #expect(place.detail == .agents)
        #expect(place.visibleChatID == "a")
        place.showList(.workspaces)
        #expect(place.visibleChatID == "a")
        place.showList(.agents)
        #expect(place.detail == .agents)
    }

    @Test func aRowOfTheListReplacesTheOpenPage() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.showList(.projects)
        place.show(.projects)
        place.projects = [.project("p")]
        place.closeHiddenPages()
        #expect(place.detail == .projects)
        #expect(place.openChatIDs.isEmpty)
        #expect(place.projects == [.project("p")])
    }

    @Test func aLinkInThePageLeavesTheListAlone() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.showPage(of: .workspaces, in: .regular)
        #expect(place.tab == .agents)
        #expect(place.detail == .workspaces)
        #expect(place.visibleChatID == nil)
        place.showPage(of: .agents, in: .regular)
        #expect(place.detail == .agents)
        place.showPage(of: .workspaces, in: .compact)
        #expect(place.tab == .workspaces)
    }

    @Test func foldingShowsTheOpenPageInItsTab() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.showList(.projects)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.visibleChatID == "a")
        place.fold(into: .regular, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.detail == .agents)
    }

    @Test func thePageComesBackAfterSettings() {
        var place = ShellPlace()
        place.agents = [.chat("a")]
        place.showList(.projects)
        place.openSettings(in: .regular)
        #expect(place.detail == .settings)
        #expect(place.visibleChatID == nil)
        place.closeHiddenPages()
        place.showList(.workspaces)
        #expect(place.visibleChatID == "a")
        place.openSettings(in: .regular)
        place.fold(into: .compact, settings: settings)
        #expect(place.tab == .agents)
        #expect(place.showsSettings)
    }
}
