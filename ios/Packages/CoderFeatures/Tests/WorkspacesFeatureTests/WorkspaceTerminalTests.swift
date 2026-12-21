import CoderModels
import PortsFeature
import CoderTestSupport
import Foundation
import QueryCache
import TerminalKit
import Testing
@testable import WorkspacesFeature

@MainActor
struct WorkspaceTerminalTests {
    private func actions(terminal: Bool = true, regions: [Region] = [], saved: ProxyChoice? = nil) -> WorkspaceActionsModel {
        WorkspaceActionsModel(
            cache: QueryCache(),
            service: WorkspacesService(
                workspaces: { _, _, _ in throw URLError(.badURL) },
                workspace: { _, _ in throw URLError(.badURL) },
                regions: { RegionsResponse(regions: regions) }
            ),
            deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false,
            terminalService: terminal ? TerminalService(connect: { _, _, _, _ in AsyncStream { _ in } }, reportUsage: { _, _ in }) : nil,
            proxies: WorkspaceProxyModel(service: WorkspaceProxyService(regions: { RegionsResponse(regions: regions) }), store: .inMemory(saved))
        )
    }

    @Test func opensTheFirstAgentsTerminalWithFreshIDs() throws {
        let workspace = try Fixture.workspace()
        #expect(WorkspaceTerminalRequest.canOpen(workspace))
        let model = actions()
        model.openTerminal(workspace)
        let first = try #require(model.terminal)
        let agent = try #require(WorkspaceTerminalRequest.agent(of: workspace))
        #expect(first.target.agentID == agent.id)
        #expect(first.target.workspaceID == workspace.id)
        #expect(first.target.command == nil)
        #expect(first.title == "Terminal")
        #expect(UUID(uuidString: first.target.reconnectionToken) != nil)

        model.openTerminal(workspace)
        let second = try #require(model.terminal)
        #expect(second.target.reconnectionToken != first.target.reconnectionToken)
        #expect(second.sessionID != first.sessionID)
    }

    @Test func commandAppsRunTheirCommand() throws {
        let workspace = try Fixture.workspace()
        let agent = try #require(WorkspaceTerminalRequest.agent(of: workspace))
        let app = try decodeJSON(WorkspaceApp.self, [
            "id": "app-1", "external": false, "slug": "claude", "display_name": "Claude Code", "command": "claude",
            "subdomain": false, "sharing_level": "owner", "health": "disabled", "hidden": false,
            "open_in": "slim-window", "statuses": [],
        ])
        let model = actions()
        model.openTerminal(workspace, app: app, agent: agent)
        #expect(model.terminal?.target.command == "claude")
        #expect(model.terminal?.title == "Claude Code")
    }

    @Test func localhostLinksForwardThroughThePrimaryRegion() async throws {
        let proxy = Region(id: "r-2", name: "sydney", displayName: "Sydney", healthy: true, pathAppURL: "", wildcardHostname: "*.syd.example.com")
        let primary = Region(id: "r-1", name: "primary", displayName: "Default", healthy: true, pathAppURL: "", wildcardHostname: "*.apps.example.com")
        let model = actions(regions: [proxy, primary])
        model.openTerminal(try Fixture.workspace())
        let request = try #require(model.terminal)
        let host = await model.portForwardHost(for: request)
        #expect(host?.rewritingLocalhost("http://localhost:3000/") == "https://3000--main--maintainer--jordan.apps.example.com/")

        var bare = primary
        bare.wildcardHostname = ""
        let noWildcard = actions(regions: [bare])
        noWildcard.openTerminal(try Fixture.workspace())
        let bareRequest = try #require(noWildcard.terminal)
        #expect(await noWildcard.portForwardHost(for: bareRequest) == nil)
    }

    @Test func localhostLinksFollowRegion() async throws {
        let proxy = Region(id: "r-2", name: "sydney", displayName: "Sydney", healthy: true, pathAppURL: "", wildcardHostname: "*.syd.example.com")
        let primary = Region(id: "r-1", name: "primary", displayName: "Default", healthy: true, pathAppURL: "", wildcardHostname: "*.apps.example.com")
        let model = actions(regions: [proxy, primary], saved: ProxyChoice(id: "r-2", auto: false))
        model.openTerminal(try Fixture.workspace())
        let request = try #require(model.terminal)
        let host = await model.portForwardHost(for: request)
        #expect(host?.rewritingLocalhost("http://localhost:3000/") == "https://3000--main--maintainer--jordan.syd.example.com/")
    }

    @Test func needsARunningBuildAndTheWebTerminalApp() throws {
        let stopped = try Fixture.workspace { $0.latestBuild.status = .stopped }
        #expect(!WorkspaceTerminalRequest.canOpen(stopped))
        let noTerminal = try Fixture.workspace { workspace in
            for index in workspace.latestBuild.resources.indices {
                for agent in (workspace.latestBuild.resources[index].agents ?? []).indices {
                    workspace.latestBuild.resources[index].agents?[agent].displayApps = [.vscode]
                }
            }
        }
        #expect(!WorkspaceTerminalRequest.canOpen(noTerminal))

        let model = actions(terminal: false)
        model.openTerminal(try Fixture.workspace())
        #expect(model.terminal == nil)
    }
}
