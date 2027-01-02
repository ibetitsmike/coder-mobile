import CoderAPI
import CoderModels
import Foundation
import Observation
import PortsFeature
import QueryCache
import TerminalKit

/// The panel's segments (docs/10 screen 12). "Terminal" holds every
/// terminal tab and "Preview" every preview tab, shown as capsules under
/// the segments (screen 14).
public enum PanelTab: String, Hashable, Sendable, CaseIterable {
    case summary, git, terminal, preview

    var title: String {
        switch self {
        case .summary: L10n.string("panel.tab.summary")
        case .git: L10n.string("panel.tab.git")
        case .terminal: L10n.string("panel.tab.terminal")
        case .preview: L10n.string("panel.tab.preview")
        }
    }
}

@MainActor
public protocol ChatPanelHosting: AnyObject {
    /// The panel is, or would open, next to the visible chat rather than
    /// over it.
    var isBesideChat: Bool { get }
    /// The keyboard is in the panel.
    var panelHasFocus: Bool { get }
}

/// The right panel of one conversation: its tabs and the watchers that
/// run while the conversation is open, panel shown or not (the web's
/// `useGitWatcher` lives on the chat page, `AgentChatPage.tsx:415-421`).
@MainActor
@Observable
public final class ChatPanelModel {
    public let chatID: String
    public let summary: ChatSummaryModel
    public let git: GitPanelModel
    public let workspace: ChatWorkspaceWatch
    public var tab: PanelTab {
        didSet { saveActiveTab() }
    }

    /// The section whose page Overview shows in the regular layout. The phone unfolds it in its list.
    public var overviewPage: OverviewSection?

    /// The terminal tab shown under "Terminal".
    public private(set) var activeTerminalID: String?
    private var userTerminals: [PanelTerminalTab] {
        didSet { saveUserTabs() }
    }

    /// The preview tab shown under "Preview".
    public internal(set) var activePreviewID: String?
    /// Every saved preview tab; `previews` are the ones this chat shows.
    var previewTabs: [PanelPreviewTab] {
        didSet { saveUserTabs() }
    }

    /// Bumped per tab when `openPreview` loads it again, the web's
    /// `previewReloadCounts`: observed, so a view showing the tab rebuilds
    /// even when its title, the active tab and the segment stay the same.
    var previewReloads: [String: Int] = [:]
    /// Bumped by `openPreview`, so the host shows the panel
    /// (`setPanelFocusRequestId`, `AgentChatPageView.tsx:576`).
    public internal(set) var focusRequest = 0
    /// Where previews come from; nil where the app opens none.
    @ObservationIgnored public var previewSupport: PanelPreviewSupport?
    @ObservationIgnored var previewHosts: [String: AppPreviewModel] = [:]
    /// Live preview hosts, least recently shown first.
    @ObservationIgnored var previewRecency: [String] = []

    /// Auto-refresh by tab, for as long as the tab exists.
    @ObservationIgnored var previewAutoRefresh: [String: PreviewAutoRefresh] = [:]
    /// The view that shows the panel. A fold replaces it.
    @ObservationIgnored public weak var host: (any ChatPanelHosting)?

    private var defaultTerminalHidden: Bool {
        didSet { persist(Self.hiddenKey(chatID), defaultTerminalHidden ? "true" : "false") }
    }

    private var builtInToken: String {
        didSet { persist(Self.tokenKey(chatID), builtInToken) }
    }
    private(set) var terminalPickerFocusRequest = 0

    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored let preferences: PanelPreferences
    /// Nil where no terminal can be reached: the panel then has no
    /// "Terminal" tab and offers no new terminal.
    @ObservationIgnored private let terminalService: TerminalService?
    /// One per panel, shared by every terminal of the chat
    /// (`AP/AgentChatPage/AgentChatPageView.tsx:302-305`).
    @ObservationIgnored private let clientSessionID = TerminalSessionID.make()
    @ObservationIgnored private var hosts: [String: TerminalHost] = [:]
    @ObservationIgnored let deploymentURL: URL
    @ObservationIgnored let portPreferences: PortProtocolPreference
    /// The shared ports the pill reads, the key the Ports sheet refetches
    /// after a change (DECISIONS P24).
    @ObservationIgnored var observedPortSharesKey: QueryKey?
    /// The Ports sheet "Manage sharing" opens.
    public var portsSheet: PortsModel?

    public init(
        chatID: String,
        cache: QueryCache,
        summary: ChatSummaryModel,
        git: GitPanelModel,
        workspace: ChatWorkspaceWatch,
        terminal: TerminalService?,
        deploymentURL: URL,
        preferences: PanelPreferences,
        portPreferences: PortProtocolPreference = .inMemory()
    ) {
        self.chatID = chatID
        self.cache = cache
        self.summary = summary
        self.git = git
        self.workspace = workspace
        terminalService = terminal
        self.deploymentURL = deploymentURL
        self.preferences = preferences
        self.portPreferences = portPreferences
        let userTabs = PanelUserTabs.decode(preferences.read(Self.tabsKey(chatID)))
        userTerminals = userTabs.terminals
        previewTabs = userTabs.previews
        defaultTerminalHidden = preferences.read(Self.hiddenKey(chatID)) == "true"
        builtInToken = preferences.read(Self.tokenKey(chatID)) ?? chatID
        let saved = preferences.read(Self.activeKey(chatID))
        if let saved, saved == PanelTerminalTab.builtInID || saved.hasPrefix("terminal-") {
            tab = .terminal
            activeTerminalID = saved
        } else if let saved, saved.hasPrefix("preview-") {
            tab = .preview
            activePreviewID = saved
        } else {
            tab = saved.flatMap(PanelTab.init(rawValue:)) ?? .summary
        }
    }

    isolated deinit {
        if let observedPortSharesKey { cache.release(observedPortSharesKey) }
    }

    /// `proxies` is the session's region; without one the panel loads its
    /// own.
    public static func live(
        chatID: String,
        cache: QueryCache,
        client: APIClient,
        hasTerminal: Bool = true,
        preferences: PanelPreferences = .userDefaults,
        portPreferences: PortProtocolPreference,
        proxies: WorkspaceProxyModel? = nil
    ) -> ChatPanelModel {
        let watcher = GitWatcher(service: .live(client: client, chatID: chatID))
        let proxies = proxies ?? WorkspaceProxyModel(service: WorkspaceProxyService(regions: {
            try await client.send(API.getWorkspaceProxyRegions())
        }))
        return ChatPanelModel(
            chatID: chatID,
            cache: cache,
            summary: .live(chatID: chatID, cache: cache, client: client),
            git: .live(chatID: chatID, cache: cache, client: client, watcher: watcher, preferences: preferences),
            workspace: ChatWorkspaceWatch(service: .live(client: client), proxies: proxies),
            terminal: hasTerminal
                ? .live(client: client, proxyBase: { proxies.proxyBaseURL() }, onProxyFailure: { proxies.proxyHandshakeFailed() })
                : nil,
            deploymentURL: client.baseURL,
            preferences: preferences,
            portPreferences: portPreferences
        )
    }

    var chat: Chat? { cache.data(.chatEntity(chatID: chatID), as: Chat.self) }
    public var workspaceID: String? { chat?.workspaceID }
    /// The bound workspace's name for the chat header (the web's
    /// `WorkspacePill`). Nil when none is bound, and while a newly bound one
    /// loads, so an attach, detach or rollback never shows the old name.
    public var workspaceName: String? {
        guard let workspaceID, let workspace = workspace.workspace, workspace.id == workspaceID else { return nil }
        return workspace.name
    }
    public var agent: WorkspaceAgent? { workspace.agent(id: chat?.agentID) }
    public var isAgentConnected: Bool { agent?.status == .connected }
    /// The latest build is running (`RightPanelAddTabControl.tsx` `isRunning`).
    public var isRunning: Bool { workspace.workspace?.latestBuild.status == .running }
    public var hasTerminal: Bool { terminalService != nil }
    public var canCreateTerminal: Bool { hasTerminal && workspace.workspace != nil && agent != nil && isRunning }

    /// "Terminal" appears once the chat has a workspace, so a stopped
    /// workspace can offer "Start workspace" there (docs/10 screen 14);
    /// "Preview" once the chat shows a preview tab.
    public var tabs: [PanelTab] {
        var tabs: [PanelTab] = workspaceID == nil || !hasTerminal ? [.summary, .git] : [.summary, .git, .terminal]
        if !previews.isEmpty { tabs.append(.preview) }
        return tabs
    }

    /// The saved tab, or the first when it no longer exists (`getEffectiveTabId`).
    public var effectiveTab: PanelTab {
        tabs.contains(tab) ? tab : .summary
    }

    /// Choosing the shown tab again leaves its page. Choosing "Preview" opens the preview that it shows.
    func choose(_ tab: PanelTab) {
        if tab == effectiveTab { leavePage(of: tab) }
        if tab == .preview, let preview = activePreview { selectPreview(preview.id) } else { self.tab = tab }
    }

    public func leavePages() {
        PanelTab.allCases.forEach(leavePage)
    }

    private func leavePage(of tab: PanelTab) {
        switch tab {
        case .summary: overviewPage = nil
        case .git: git.openFile = nil
        case .terminal, .preview: break
        }
    }

    // MARK: Terminals

    /// The built-in Terminal, then the user's terminals; both need the
    /// workspace and its agent (`AgentChatPageView.tsx:381-405`).
    public var terminals: [PanelTerminalItem] {
        guard workspace.workspace != nil, agent != nil else { return [] }
        let builtIn = defaultTerminalHidden ? [] : [PanelTerminalTab.builtIn(reconnectionToken: builtInToken)]
        return PanelTerminalItem.name(builtIn + userTerminals)
    }

    public var activeTerminal: PanelTerminalItem? {
        let terminals = terminals
        return terminals.first { $0.id == activeTerminalID } ?? terminals.first
    }

    public func selectTerminal(_ id: String) {
        activeTerminalID = id
        tab = .terminal
    }

    /// "New terminal tab": reopens a closed built-in Terminal instead of
    /// adding "Terminal 2" with no "Terminal" (`AgentChatPageView.tsx:459-481`).
    public func newTerminal() {
        guard canCreateTerminal else { return }
        if defaultTerminalHidden {
            defaultTerminalHidden = false
            selectTerminal(PanelTerminalTab.builtInID)
            return
        }
        let tab = PanelTerminalTab.make()
        userTerminals.append(tab)
        selectTerminal(tab.id)
    }

    /// A command app opens, or activates, its own terminal tab
    /// (`AgentChatPageView.tsx:511-535`).
    public func openCommandApp(_ app: WorkspaceApp) {
        guard canCreateTerminal, let command = app.command else { return }
        if let existing = userTerminals.first(where: { $0.sourceAppId == app.id }) {
            selectTerminal(existing.id)
            return
        }
        let tab = PanelTerminalTab.make(label: app.displayName ?? app.slug, initialCommand: command, sourceAppId: app.id)
        userTerminals.append(tab)
        selectTerminal(tab.id)
    }

    private enum TerminalClose {
        case manual
        case shellExit(hadFocus: Bool)
    }

    public func closeTerminal(_ id: String) {
        closeTerminal(id, reason: .manual)
    }

    /// A manual close preserves the built-in token. A shell exit rotates it
    /// because reattaching to the exited session would replay its exit.
    private func closeTerminal(_ id: String, reason: TerminalClose) {
        let terminals = terminals
        let wasActive = activeTerminal?.id == id
        hosts.removeValue(forKey: id)?.stop()
        if id == PanelTerminalTab.builtInID {
            if case .shellExit = reason { builtInToken = UUID().uuidString.lowercased() }
            defaultTerminalHidden = true
        } else {
            userTerminals.removeAll { $0.id == id }
        }
        guard wasActive, let index = terminals.firstIndex(where: { $0.id == id }) else { return }
        let neighbor = terminals.dropFirst(index + 1).first ?? terminals.prefix(index).last
        activeTerminalID = neighbor?.id
        guard tab == .terminal else { return }
        if let neighbor {
            saveActiveTab()
            if case .shellExit(let hadFocus) = reason { host(for: neighbor)?.focusOnNextAttach = hadFocus }
        } else {
            tab = .git
            if case .shellExit(true) = reason { terminalPickerFocusRequest += 1 }
        }
    }

    /// "Restart" after the terminal's process exited: the tab gets a new
    /// session under a new token (`TerminalPage.tsx` `restartSession`).
    public func restartTerminal(_ id: String) {
        let token = UUID().uuidString.lowercased()
        if id == PanelTerminalTab.builtInID {
            builtInToken = token
        } else if let index = userTerminals.firstIndex(where: { $0.id == id }) {
            userTerminals[index].reconnectionToken = token
        } else {
            return
        }
        hosts[id]?.restart(reconnectionToken: token)
    }

    /// The tab's terminal, kept while the tab exists so switching tabs
    /// reattaches to the same emulator.
    public func host(for item: PanelTerminalItem) -> TerminalHost? {
        guard let terminalService, let workspaceID = workspace.workspace?.id, let agentID = agent?.id else { return nil }
        let target = TerminalTarget(
            workspaceID: workspaceID,
            agentID: agentID,
            reconnectionToken: item.tab.reconnectionToken,
            command: item.tab.initialCommand
        )
        if let host = hosts[item.id], host.target == target { return host }
        hosts[item.id]?.stop()
        let host = TerminalHost(target: target, sessionID: clientSessionID, service: terminalService)
        host.portForward = { [weak self] in self?.portForwardHost }
        host.onShellExit = { [weak self, id = item.id] hadFocus in
            guard let self, chat != nil else { return }
            closeTerminal(id, reason: .shellExit(hadFocus: hadFocus))
        }
        hosts[item.id] = host
        return host
    }

    // MARK: Add panel menu

    /// "Browser": the agent's `agent-browser` app when embeddable and
    /// healthy or without a health check (`getAgentBrowserApp`,
    /// `site/src/modules/apps/apps.ts:310-327`). Version 1 opens it in the
    /// system browser (docs/10 screen 14).
    public var browserURL: URL? {
        guard let agent, let app = agent.apps.first(where: { $0.slug == Self.browserSlug }),
              Self.isEmbeddable(app), app.health == .healthy || app.health == .disabled,
              let link = link(app, agent: agent), case .url(let url) = link else { return nil }
        return url
    }

    /// Non-hidden apps other than `agent-browser`.
    public var apps: [PanelAppItem] {
        appItems().filter { $0.app.slug != Self.browserSlug }
    }

    /// Every app that is not hidden.
    func appItems() -> [PanelAppItem] {
        guard let agent else { return [] }
        return agent.apps.filter { !$0.hidden }.compactMap { app in
            guard let link = link(app, agent: agent) else { return nil }
            let action: PanelAppItem.Action = switch link {
            case .terminal: .terminal
            case .url(let url): .open(url)
            case .blocked: .blocked
            }
            return PanelAppItem(app: app, action: action)
        }
    }

    /// `canShowPortForwarding`: a wildcard host and the agent's
    /// `port_forwarding_helper` display app (`usePortsData.ts:17-24`).
    public var canShowPorts: Bool {
        guard let agent, let host = workspace.region?.wildcardHostname else { return false }
        return !host.trimmingCharacters(in: .whitespaces).isEmpty && agent.displayApps.contains(.portForwardingHelper)
    }

    /// Where `localhost` links in the chat and its terminals lead
    /// (`AgentChatPage.tsx:716-725`, `TerminalPanel.tsx:132-140`).
    public var portForwardHost: PortForwardHost? {
        guard let agent, let ws = workspace.workspace else { return nil }
        return PortForwardHost(agent: agent, workspace: ws, deployment: deploymentURL, region: workspace.region)
    }

    public var ports: [PanelPortItem] {
        guard canShowPorts else { return [] }
        return workspace.ports.map { port in
            PanelPortItem(port: port.port, processName: port.processName, url: listeningPortURL(port.port))
        }
    }

    /// A listening port's URL with the workspace's listening protocol.
    func listeningPortURL(_ port: Int) -> URL? {
        guard let ws = workspace.workspace else { return nil }
        return portForwardHost?.url(port: port, https: portPreferences.value(workspaceID: ws.id) == .https)
    }

    /// Polls the listening ports while the agent offers port forwarding.
    /// The caller restarts it when `portsAgentID` changes.
    public var portsAgentID: String? {
        canShowPorts && isAgentConnected ? agent?.id : nil
    }

    public func runPorts() async {
        guard let agentID = portsAgentID else { return }
        await workspace.pollPorts(agentID: agentID)
    }

    private func link(_ app: WorkspaceApp, agent: WorkspaceAgent) -> WorkspaceAppLink? {
        guard let ws = workspace.workspace else { return nil }
        return WorkspaceAppLink(app: app, workspace: ws, agent: agent, deployment: deploymentURL, region: workspace.region)
    }

    static let browserSlug = "agent-browser"

    /// `isWorkspaceAppEmbeddable` (`apps.ts:306-308`).
    static func isEmbeddable(_ app: WorkspaceApp) -> Bool {
        !app.hidden && !(app.external && app.url != nil) && app.command == nil
    }

    // MARK: Watchers

    /// Runs the git socket while the agent is connected. The caller restarts
    /// it when `isAgentConnected` changes.
    public func runGitWatcher() async {
        git.isAgentConnected = isAgentConnected
        guard isAgentConnected else { return }
        await git.watcher.run()
    }

    public func runWorkspaceWatch() async {
        guard let workspaceID else { return }
        async let watch: Void = workspace.run(workspaceID: workspaceID)
        async let repair: Void = repairAgentBinding()
        _ = await (watch, repair)
    }

    /// A rebuild can give the workspace a new agent, leaving the chat's
    /// `agent_id` stale until a chat read repairs it. Refetches the chat once
    /// per build and binding, then every 30 s while it stays unresolved
    /// (`useWorkspaceWatch.ts:53-63`, `AgentChatPage.tsx:114,165-179`).
    func repairAgentBinding() async {
        let retry = RetryTask()
        var last: String??
        await withTaskCancellationHandler {
            for await key in Observations({ [weak self] in self?.agentBindingRepairKey }) {
                if Task.isCancelled { break }
                if last == .some(key) { continue }
                last = key
                retry.replace(with: nil)
                guard key != nil else { continue }
                retry.replace(with: Task { [weak self, cache, chatID] in
                    while !Task.isCancelled, self != nil {
                        await cache.refetch(.chatEntity(chatID: chatID))
                        do { try await Task.sleep(for: Self.agentBindingRepairInterval) } catch { return }
                    }
                })
            }
        } onCancel: {
            Task { @MainActor in retry.replace(with: nil) }
        }
        retry.replace(with: nil)
    }

    static let agentBindingRepairInterval = Duration.seconds(30)

    /// Non-nil while the chat's agent is missing from a running build
    /// (`isChatAgentBindingUnresolved`, `watchedWorkspace.ts:63-73`).
    var agentBindingRepairKey: String? {
        guard let current = workspace.workspace, current.latestBuild.status == .running else { return nil }
        let agents = current.latestBuild.agents
        guard !agents.isEmpty, !agents.contains(where: { $0.id == chat?.agentID }) else { return nil }
        return "\(current.latestBuild.id):\(chat?.agentID ?? "")"
    }

    // MARK: Persistence

    func saveActiveTab() {
        let value = switch tab {
        case .terminal: activeTerminal?.id ?? PanelTerminalTab.builtInID
        case .preview: activePreview?.id ?? tab.rawValue
        default: tab.rawValue
        }
        persist(Self.activeKey(chatID), value)
    }

    private func saveUserTabs() {
        persist(Self.tabsKey(chatID), PanelUserTabs.encode(terminals: userTerminals, previews: previewTabs))
    }

    public static func clearPersistedState(for chatID: String, preferences: PanelPreferences) {
        for key in [activeKey(chatID), tabsKey(chatID), hiddenKey(chatID), tokenKey(chatID)] {
            preferences.write(key, nil)
        }
    }

    /// A tab can be selected before the chat finishes loading.
    private func persist(_ key: String, _ value: String) {
        guard chat?.archived != true else { return }
        preferences.write(key, value)
    }

    static func activeKey(_ chatID: String) -> String { "agents.last-active-tab.\(chatID)" }
    static func tabsKey(_ chatID: String) -> String { "agents.right-panel-tabs.\(chatID)" }
    static func tokenKey(_ chatID: String) -> String { "agents.default-terminal-reconnection-token.\(chatID)" }
    static func hiddenKey(_ chatID: String) -> String { "agents.default-terminal-hidden.\(chatID)" }
}

@MainActor
private final class RetryTask {
    private var task: Task<Void, Never>?

    func replace(with next: Task<Void, Never>?) {
        task?.cancel()
        task = next
    }
}
