import CoderModels
import Foundation
import PortsFeature
import TerminalKit

/// A full-screen terminal opened from a workspace (docs/10 screen 14
/// without the panel chrome). Like the web's terminal page, each open gets
/// a new reconnection token and client session ID (`TerminalPage.tsx:42-49`).
public struct WorkspaceTerminalRequest: Identifiable, Sendable {
    public let id: String
    public let target: TerminalTarget
    public let sessionID: String
    /// The command app's name, else "Terminal".
    public let title: String
    public let lifecycle: WorkspaceAgentLifecycle
    let workspace: Workspace
    let agent: WorkspaceAgent

    /// The terminal page's agent: the first top-level agent
    /// (`WorkspacesTable.tsx:738-741`, `getMatchingAgentOrFirst`).
    public static func agent(of workspace: Workspace) -> WorkspaceAgent? {
        let agents = workspace.latestBuild.resources.flatMap { $0.agents ?? [] }
        return agents.first { $0.parentID == nil } ?? agents.first
    }

    /// "Open terminal" needs a running build and the agent's `web_terminal`
    /// display app (`WorkspacesTable.tsx:799-815`).
    public static func canOpen(_ workspace: Workspace) -> Bool {
        workspace.latestBuild.status == .running && agent(of: workspace)?.displayApps.contains(.webTerminal) == true
    }

    init(workspace: Workspace, agent: WorkspaceAgent, app: WorkspaceApp?) {
        let token = UUID().uuidString.lowercased()
        id = token
        target = TerminalTarget(workspaceID: workspace.id, agentID: agent.id, reconnectionToken: token, command: app?.command)
        sessionID = TerminalSessionID.make()
        title = app.map { $0.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? $0.slug } ?? L10n.string("detail.terminal")
        lifecycle = agent.lifecycleState
        self.workspace = workspace
        self.agent = agent
    }
}

extension WorkspaceActionsModel {
    /// Opens the workspace's terminal, or a command app's terminal on `agent`.
    public func openTerminal(_ workspace: Workspace, app: WorkspaceApp? = nil, agent: WorkspaceAgent? = nil) {
        guard terminalService != nil, let agent = agent ?? WorkspaceTerminalRequest.agent(of: workspace) else { return }
        terminal = WorkspaceTerminalRequest(workspace: workspace, agent: agent, app: app)
    }

    /// Where the terminal's `localhost` links lead, through the region in
    /// use (`TerminalPage.tsx:102-113`).
    func portForwardHost(for request: WorkspaceTerminalRequest) async -> PortForwardHost? {
        await proxies.load()
        return PortForwardHost(agent: request.agent, workspace: request.workspace, deployment: deploymentURL, region: proxies.region)
    }
}
