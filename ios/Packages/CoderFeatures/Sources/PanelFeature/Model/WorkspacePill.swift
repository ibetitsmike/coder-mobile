import CoderModels
import Foundation
import PortsFeature
import QueryCache

/// `getWorkspaceStatus` (`AP/components/StatusIcon.tsx:33-62`) over
/// `getDisplayWorkspaceStatus` (`site/src/utils/workspace.tsx:194-266`):
/// the workspace pill's icon type and its "Workspace {status}" label.
public struct WorkspacePillStatus: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case success, active, inactive, error, danger, warning }

    public var kind: Kind
    public var text: String
    public var label: String

    public init(workspace: Workspace, agent: WorkspaceAgent?) {
        var (kind, text) = Self.display(workspace.latestBuild)
        if workspace.latestBuild.status == .running {
            switch agent?.lifecycleState {
            case .created?, .starting?:
                kind = .active
                text = L10n.string("pill.status.preparing")
            case .startError?, .startTimeout?:
                kind = .warning
                text = L10n.string("pill.status.startupFailed")
            default:
                break
            }
        }
        let healthy = workspace.health.healthy
        self.kind = healthy ? kind : .warning
        self.text = text
        label = L10n.format(healthy ? "pill.statusLabel" : "pill.statusLabel.unhealthy", text.lowercased())
    }

    /// The lucide monitor of `StatusIcon.tsx:13-23` in SF Symbols.
    public var systemImage: String {
        switch kind {
        case .success: "display"
        case .active: "arrow.trianglehead.2.clockwise"
        case .inactive: "pause.circle"
        case .error, .danger, .warning: "exclamationmark.triangle"
        }
    }

    static func overview(workspace: Workspace, agent: WorkspaceAgent?, now: Date) -> (kind: Kind, text: String) {
        let build = workspace.latestBuild
        guard build.status == .running else { return display(build) }
        if agent?.lifecycleState == .startError || agent?.lifecycleState == .startTimeout {
            return (.warning, L10n.string("pill.status.startupFailed"))
        }
        let failing = workspace.health.failingAgents
        let waiting = !failing.isEmpty && failing.allSatisfy { id in
            build.resources.lazy.flatMap { $0.agents ?? [] }.first { $0.id == id }?.status == .connecting
        }
        if !workspace.health.healthy && !waiting { return (.warning, L10n.string("overview.unhealthy")) }
        if let deadline = build.deadline?.date {
            let remaining = deadline.timeIntervalSince(now)
            if remaining <= 0 { return (.active, L10n.string("pill.status.stopping")) }
            if remaining < 3600 || (build.maxDeadline?.date.timeIntervalSince(now) ?? .infinity) < 7200 {
                let duration = humanDurationShort(ceil(remaining / 60) * 60)
                return (.warning, L10n.format("overview.stopsIn", duration))
            }
        }
        if waiting || agent?.lifecycleState == .created || agent?.lifecycleState == .starting {
            return (.active, L10n.string("pill.status.preparing"))
        }
        return display(build)
    }

    private static func display(_ build: WorkspaceBuild) -> (Kind, String) {
        switch build.status {
        case .running: (.success, L10n.string("pill.status.running"))
        case .starting: (.active, L10n.string("pill.status.starting"))
        case .stopping: (.inactive, L10n.string("pill.status.stopping"))
        case .stopped: (.inactive, L10n.string("pill.status.stopped"))
        case .deleting: (.danger, L10n.string("pill.status.deleting"))
        case .deleted: (.danger, L10n.string("pill.status.deleted"))
        case .canceling: (.inactive, L10n.string("pill.status.canceling"))
        case .canceled: (.inactive, L10n.string("pill.status.canceled"))
        case .failed: (.error, L10n.string("pill.status.failed"))
        // `getPendingStatusLabel` (`site/src/utils/provisionerJob.ts:3-10`).
        case .pending:
            (.active, build.job.queueSize == 0
                ? L10n.string("pill.status.pending")
                : L10n.format("pill.status.pending.queue", build.job.queuePosition))
        case .unknown: (.active, L10n.string("pill.status.loading"))
        }
    }
}

/// A listening or shared port of the pill's Ports menu
/// (`AP/components/WorkspacePillPorts.tsx:148-221`).
public struct PillPort: Identifiable, Equatable, Sendable {
    public var port: Int
    /// The process for a listening port, the share level for a shared one.
    public var detail: String
    /// `RadioIcon` for a listening port; the share level's lock otherwise
    /// (`WorkspacePillPorts.tsx:294-299`).
    public var systemImage = "dot.radiowaves.left.and.right"
    public var url: URL?
    public var id: Int { port }
}

extension ChatPanelModel {
    /// The pill for the bound workspace once it has loaded.
    public var workspacePill: WorkspacePillStatus? {
        guard let workspaceID, let current = workspace.workspace, current.id == workspaceID else { return nil }
        return WorkspacePillStatus(workspace: current, agent: agent)
    }

    /// Every app that is not hidden (`WorkspacePill.tsx:91`), the browser
    /// included.
    public var pillApps: [PanelAppItem] { appItems() }

    /// The agent offers the web terminal (`WorkspacePill.tsx:88`).
    public var hasWebTerminal: Bool { agent?.displayApps.contains(.webTerminal) ?? false }

    /// `ssh {agent}.{workspace}.{owner}.{suffix}` once the deployment's SSH
    /// config has loaded (`WorkspacePill.tsx:69-73`).
    public var sshCommand: String? {
        guard let agent, let ws = workspace.workspace, let suffix = workspace.sshHostnameSuffix, !suffix.isEmpty else { return nil }
        return "ssh \(agent.name).\(ws.name).\(ws.ownerName).\(suffix)"
    }

    /// The listening ports once loaded (`totalCount`).
    public var pillPortCount: Int? { workspace.hasLoadedPorts ? workspace.ports.count : nil }

    /// The cached shares the Ports sheet changes (`usePortsData.ts:54-59`).
    private var agentShares: [WorkspaceAgentPortShare]? {
        guard let agent, let ws = workspace.workspace,
              let shares = cache.data(.workspacePortShares(workspaceID: ws.id), as: WorkspaceAgentPortShares.self) else { return nil }
        return shares.shares.filter { $0.agentName == agent.name }
    }

    /// Listening ports that are not shared (`usePortsData.ts:66-71`), with
    /// the workspace's listening protocol.
    public var pillListeningPorts: [PillPort] {
        let shared = Set((agentShares ?? []).map(\.port))
        return workspace.ports.filter { !shared.contains($0.port) }.map { port in
            PillPort(port: port.port, detail: port.processName, url: listeningPortURL(port.port))
        }
    }

    public var pillSharedPorts: [PillPort] {
        guard let agent, let ws = workspace.workspace else { return [] }
        return (agentShares ?? []).map { share in
            PillPort(
                port: share.port,
                detail: Self.shareLevelLabel(share.shareLevel),
                systemImage: Self.shareLevelImage(share.shareLevel),
                url: WorkspaceAppLink.port(
                    share.port, agent: agent, workspace: ws, deployment: deploymentURL, region: workspace.region,
                    https: share.shareProtocol == .https
                )
            )
        }
    }

    /// "No open ports detected." once both lists loaded empty.
    public var pillHasNoPorts: Bool {
        workspace.hasLoadedPorts && agentShares != nil && pillListeningPorts.isEmpty && pillSharedPorts.isEmpty
    }

    /// Loads the ports when the menu opens, as `usePortsData` does while
    /// the pill's menu is open and the agent connected. The shares stay
    /// observed in the cache, so a change in the Ports sheet shows here.
    public func refreshPillPorts() async {
        guard canShowPorts, isAgentConnected, let agentID = agent?.id, let workspaceID = workspace.workspace?.id else { return }
        let key = QueryKey.workspacePortShares(workspaceID: workspaceID)
        if observedPortSharesKey == key {
            Task { [cache] in await cache.refetch(key) }
        } else {
            if let observedPortSharesKey { cache.release(observedPortSharesKey) }
            observedPortSharesKey = key
            let fetch = workspace.service.ports.portShares
            cache.observe(QueryDefinition(key: key) { try await fetch(workspaceID) })
        }
        await workspace.refreshPorts(agentID: agentID)
    }

    /// "Manage sharing" opens the Ports sheet in the app, where the web
    /// links to the workspace page (`WorkspacePillPorts.tsx:212-218`).
    public func showPortsSheet() {
        guard canShowPorts, let agent, let ws = workspace.workspace, let host = portForwardHost else { return }
        portsSheet = PortsModel(
            workspace: ws,
            agent: agent,
            host: host,
            listeningPorts: workspace.hasLoadedPorts ? workspace.ports : nil,
            service: workspace.service.ports,
            cache: cache,
            preferences: portPreferences
        )
    }

    /// "Terminal": shows the panel's terminal, reopening the built-in one
    /// when it was closed. The web opens the terminal page in a new window.
    public func showTerminal() {
        if let active = activeTerminal {
            selectTerminal(active.id)
        } else {
            newTerminal()
        }
    }

    static func shareLevelImage(_ level: WorkspaceAgentPortShareLevel) -> String {
        switch level {
        case .public: "lock.open"
        case .organization: "building.2"
        default: "lock"
        }
    }

    /// `capitalize` of the share level.
    static func shareLevelLabel(_ level: WorkspaceAgentPortShareLevel) -> String {
        switch level {
        case .authenticated: L10n.string("pill.shareLevel.authenticated")
        case .organization: L10n.string("pill.shareLevel.organization")
        case .owner: L10n.string("pill.shareLevel.owner")
        case .public: L10n.string("pill.shareLevel.public")
        case .unknown(let raw): raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}
