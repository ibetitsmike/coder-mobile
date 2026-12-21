import CoderModels
import CoderRealtime
import Foundation
import PortsFeature
import QueryCache
import Testing
import TerminalKit
@testable import PanelFeature

@MainActor
struct TerminalTabsTests {
    @Test func builtInTerminalNeedsWorkspaceAndAgent() async {
        let (model, _) = makePanel(runsWatch: false)
        #expect(model.terminals.isEmpty)
        #expect(model.tabs == [.summary, .git, .terminal])

        let (ready, _) = makePanel()
        await until { !ready.terminals.isEmpty }
        #expect(ready.terminals.map(\.label) == ["Terminal"])
        #expect(ready.terminals.first?.tab.reconnectionToken == "chat-1")
        #expect(ready.canCreateTerminal)
    }

    @Test func noWorkspaceHidesTheTerminalSegment() {
        let (model, _) = makePanel(chatExtra: [:], runsWatch: false)
        #expect(model.tabs == [.summary, .git])
    }

    @Test func newTerminalNumbersByPositionAndPersistsTheWebShape() async throws {
        let (model, preferences) = makePanel()
        await until { model.canCreateTerminal }
        model.newTerminal()
        model.newTerminal()
        #expect(model.terminals.map(\.label) == ["Terminal", "Terminal 2", "Terminal 3"])
        let last = try #require(model.terminals.last)
        #expect(model.activeTerminal?.id == last.id)
        #expect(model.tab == .terminal)
        #expect(last.id.hasPrefix("terminal-"))
        #expect(preferences.read("agents.last-active-tab.chat-1") == last.id)

        let stored = try #require(preferences.read("agents.right-panel-tabs.chat-1"))
        let objects = try #require(try JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [[String: Any]])
        #expect(objects.count == 2)
        #expect(objects.allSatisfy { $0["kind"] as? String == "terminal" && $0["reconnectionToken"] is String })
        #expect(objects.allSatisfy { $0["label"] == nil && $0["initialCommand"] == nil })

        // Closing the middle one renumbers the rest.
        model.closeTerminal(model.terminals[1].id)
        #expect(model.terminals.map(\.label) == ["Terminal", "Terminal 2"])
        #expect(model.activeTerminal?.id == last.id)
    }

    @Test func closingTheBuiltInHidesItAndNewTerminalReopensIt() async {
        let (model, preferences) = makePanel()
        await until { model.canCreateTerminal }
        model.newTerminal()
        model.selectTerminal("terminal")
        model.closeTerminal("terminal")
        #expect(preferences.read("agents.default-terminal-hidden.chat-1") == "true")
        #expect(model.terminals.map(\.label) == ["Terminal"])
        #expect(model.terminals.first?.id != "terminal")
        // The right neighbor becomes active when the first tab closes.
        #expect(model.activeTerminal?.id == model.terminals.first?.id)

        model.newTerminal()
        #expect(model.terminals.map(\.id).first == "terminal")
        #expect(model.terminals.count == 2)
        #expect(model.activeTerminal?.id == "terminal")
        #expect(model.activeTerminal?.tab.reconnectionToken == "chat-1")
        #expect(preferences.read("agents.default-terminal-hidden.chat-1") == "false")
    }

    @Test func droppedShellReattachesButExitClosesAndReplacesTheBuiltInSession() async throws {
        let (events, socket) = AsyncStream<RealtimeEvent>.makeStream()
        let service = TerminalService(connect: { _, _, _, _ in events }, reportUsage: { _, _ in })
        let (model, preferences) = makePanel(terminal: service)
        await until { model.canCreateTerminal }
        model.selectTerminal("terminal")
        let tab = try #require(model.activeTerminal)
        let host = try #require(model.host(for: tab))
        host.attach()
        socket.yield(.open)
        socket.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 2000, retryingAt: .now)))
        await until { host.status == .disconnected }
        #expect(model.activeTerminal?.tab == tab.tab)
        socket.yield(.open)
        await until { host.status == .connected }
        socket.yield(.closed(SocketClosed(closeCode: 4000, reason: "")))
        socket.finish()
        await until { model.terminals.isEmpty }
        #expect(model.tab == .git)
        #expect(preferences.read("agents.default-terminal-hidden.chat-1") == "true")
        let replacement = try #require(preferences.read("agents.default-terminal-reconnection-token.chat-1"))
        #expect(UUID(uuidString: replacement) != nil)
        model.newTerminal()
        #expect(model.activeTerminal?.tab.reconnectionToken == replacement)
        let (reopened, _) = makePanel(preferences: preferences)
        await until { reopened.canCreateTerminal }
        #expect(reopened.activeTerminal?.tab.reconnectionToken == replacement)
    }

    private var exitingTerminal: TerminalService {
        TerminalService(connect: { _, _, _, _ in
            AsyncStream { socket in
                socket.yield(.open)
                socket.yield(.closed(SocketClosed(closeCode: 4000, reason: "1")))
                socket.finish()
            }
        }, reportUsage: { _, _ in })
    }

    @Test func exitedUserShellSelectsTheNextTabButCommandOutputStays() async throws {
        let (model, preferences) = makePanel(
            apps: [app(id: "cmd", slug: "tests", command: "make test")], terminal: exitingTerminal
        )
        await until { model.canCreateTerminal }
        model.newTerminal()
        let shell = try #require(model.activeTerminal)
        let item = try #require(model.apps.first)
        model.openCommandApp(item.app)
        let command = try #require(model.activeTerminal)
        model.selectTerminal(shell.id)
        let host = try #require(model.host(for: shell))
        host.attach()
        await until { model.activeTerminal?.id == command.id }
        let next = try #require(model.host(for: command))
        #expect(next.focusOnNextAttach == false)
        next.attach()
        await until { next.status == .exited(code: 1) }
        #expect(model.activeTerminal?.id == command.id)
        #expect(model.terminals.map(\.id) == ["terminal", command.id])
        let stored = PanelUserTabs.decode(preferences.read("agents.right-panel-tabs.chat-1"))
        #expect(stored.terminals == [command.tab])
        #expect(preferences.read("agents.default-terminal-reconnection-token.chat-1") == nil)
    }

    @Test func commandAppOpensOneLabeledTerminal() async throws {
        let (model, _) = makePanel(apps: [app(id: "app-1", slug: "claude", displayName: "Claude Code", command: "claude")])
        await until { model.canCreateTerminal }
        #expect(model.apps.map(\.action) == [.terminal])
        let item = try #require(model.apps.first)
        model.openCommandApp(item.app)
        model.newTerminal()
        model.openCommandApp(item.app)
        #expect(model.terminals.map(\.label) == ["Terminal", "Claude Code", "Terminal 2"])
        let claude = model.terminals[1]
        #expect(claude.tab.initialCommand == "claude")
        #expect(claude.tab.sourceAppId == "app-1")
        #expect(model.activeTerminal?.id == claude.id)
        #expect(model.host(for: claude)?.target.command == "claude")
    }

    @Test func restartGivesTheTabANewTokenOnTheSameHost() async throws {
        let (model, preferences) = makePanel()
        await until { model.canCreateTerminal }
        model.newTerminal()
        let builtIn = try #require(model.terminals.first)
        let user = try #require(model.terminals.last)
        let builtInHost = try #require(model.host(for: builtIn))
        let userHost = try #require(model.host(for: user))

        model.restartTerminal(builtIn.id)
        model.restartTerminal(user.id)

        let restartedBuiltIn = try #require(model.terminals.first)
        let restartedUser = try #require(model.terminals.last)
        #expect(restartedBuiltIn.tab.reconnectionToken != "chat-1")
        #expect(restartedUser.tab.reconnectionToken != user.tab.reconnectionToken)
        #expect(model.host(for: restartedBuiltIn) === builtInHost)
        #expect(model.host(for: restartedUser) === userHost)
        #expect(builtInHost.target.reconnectionToken == restartedBuiltIn.tab.reconnectionToken)
        #expect(userHost.target.reconnectionToken == restartedUser.tab.reconnectionToken)

        let (reopened, _) = makePanel(preferences: preferences)
        await until { !reopened.terminals.isEmpty }
        #expect(reopened.terminals.map(\.tab.reconnectionToken) == [restartedBuiltIn.tab.reconnectionToken, restartedUser.tab.reconnectionToken])
    }

    @Test func persistedTabsDropOtherKindsAndBadEntries() {
        let stored = """
        [{"id":"terminal-a","kind":"terminal","reconnectionToken":"r-a"},
         {"id":"port-1","kind":"port","label":"Port 3000","agentId":"x","port":3000,"protocol":"http"},
         {"id":"terminal-b","kind":"terminal"},
         {"id":"terminal-c","kind":"terminal","label":"go","reconnectionToken":"r-c","initialCommand":"go test"}]
        """
        let tabs = PanelUserTabs.decode(stored).terminals
        #expect(tabs.map(\.id) == ["terminal-a", "terminal-c"])
        #expect(tabs.last?.label == "go")
        #expect(PanelUserTabs.decode("not json").terminals.isEmpty)
        #expect(PanelUserTabs.decode(nil).terminals.isEmpty)
    }

    @Test func restoresTheSavedTerminalTab() async {
        let preferences = PanelPreferences.inMemory()
        preferences.write("agents.right-panel-tabs.chat-1", #"[{"id":"terminal-a","kind":"terminal","reconnectionToken":"r-a"}]"#)
        preferences.write("agents.last-active-tab.chat-1", "terminal-a")
        let (model, _) = makePanel(preferences: preferences)
        await until { !model.terminals.isEmpty }
        #expect(model.tab == .terminal)
        #expect(model.activeTerminal?.id == "terminal-a")
        #expect(model.terminals.map(\.label) == ["Terminal", "Terminal 2"])
    }

    @Test func archivingDoesNotClearAnotherAccountsPanel() {
        let store = PanelPreferences.inMemory()
        let first = store.scoped(to: "first")
        let second = store.scoped(to: "second")
        let key = ChatPanelModel.tokenKey("shared")
        first.write(key, "one")
        second.write(key, "two")
        #expect(first.read(key) == "one")
        ChatPanelModel.clearPersistedState(for: "shared", preferences: first)
        #expect(first.read(key) == nil)
        #expect(second.read(key) == "two")
    }

    @Test func archiveClearsOnlyThisChatsPanelEvenWithAShellExiting() async throws {
        let (model, preferences) = makePanel(terminal: exitingTerminal)
        await until { model.canCreateTerminal }
        model.newTerminal()
        let shell = try #require(model.activeTerminal)
        let host = try #require(model.host(for: shell))
        model.restartTerminal("terminal")
        model.closeTerminal("terminal")
        let keys = ["last-active-tab", "right-panel-tabs", "default-terminal-hidden", "default-terminal-reconnection-token"]
        for key in keys {
            #expect(preferences.read("agents.\(key).chat-1") != nil)
            preferences.write("agents.\(key).chat-2", "unchanged")
        }
        host.attach()
        model.cache.applyChatArchiveStateToCaches(model.chatID, archived: true)
        ChatPanelModel.clearPersistedState(for: model.chatID, preferences: preferences)
        await until { model.terminals.isEmpty }
        for key in keys {
            #expect(preferences.read("agents.\(key).chat-1") == nil)
            #expect(preferences.read("agents.\(key).chat-2") == "unchanged")
        }
    }

    @Test func archivedChatsWriteNothing() async throws {
        let (model, preferences) = makePanel(
            chatExtra: ["workspace_id": workspaceID, "agent_id": agentID, "archived": true], terminal: exitingTerminal
        )
        await until { model.canCreateTerminal }
        let shell = try #require(model.activeTerminal)
        let host = try #require(model.host(for: shell))
        host.attach()
        model.newTerminal()
        let activeID = model.activeTerminal?.id
        await until { model.terminals.count == 1 }
        #expect(model.activeTerminal?.id == activeID)
        model.tab = .git
        #expect(preferences.read("agents.default-terminal-hidden.chat-1") == nil)
        #expect(preferences.read("agents.default-terminal-reconnection-token.chat-1") == nil)
        #expect(preferences.read("agents.right-panel-tabs.chat-1") == nil)
        #expect(preferences.read("agents.last-active-tab.chat-1") == nil)
    }

    @Test func stoppedWorkspaceOffersStart() async {
        let (model, _) = makePanel(status: "stopped", transition: "stop")
        await until { model.workspace.workspace != nil }
        #expect(!model.canCreateTerminal)
        #expect(model.workspace.startAction == .start)

        let (outdated, _) = makePanel(status: "stopped", transition: "stop", workspaceExtra: [
            "outdated": true, "template_require_active_version": true,
        ])
        await until { outdated.workspace.workspace != nil }
        #expect(outdated.workspace.startAction == .update)

        let (failedStop, _) = makePanel(status: "failed", transition: "stop")
        await until { failedStop.workspace.workspace != nil }
        #expect(failedStop.workspace.startAction == nil)
    }

    @Test func startUsesTheBuildsTemplateVersion() async {
        let calls = CallBox()
        let (model, _) = makePanel(status: "stopped", transition: "stop", start: { id, version in calls.append("\(id) \(version)") })
        await until { model.workspace.workspace != nil }
        model.workspace.startWorkspace()
        await until { !model.workspace.isStarting }
        #expect(calls.all == ["\(workspaceID) tv-1"])
        #expect(model.workspace.startError == nil)
    }

    @Test func portsNeedAWildcardHostAndTheHelper() async throws {
        let (model, _) = makePanel(displayApps: ["web_terminal", "port_forwarding_helper"], wildcard: "*.apps.example.com")
        await until { model.canShowPorts }
        let poll = Task { await model.runPorts() }
        await until { !model.ports.isEmpty }
        poll.cancel()
        let port = try #require(model.ports.first)
        #expect(port.processName == "coderd")
        #expect(port.url?.absoluteString == "https://3000--main--dev--jordan.apps.example.com/")

        let (noHelper, _) = makePanel(wildcard: "*.apps.example.com")
        await until { noHelper.workspace.workspace != nil && !noHelper.workspace.regions.isEmpty }
        #expect(!noHelper.canShowPorts)
        #expect(noHelper.portsAgentID == nil)
    }

    @Test func linksFollowRegion() async throws {
        let sydney: [String: Any] = [
            "id": "r-2", "name": "sydney", "display_name": "Sydney", "icon_url": "", "healthy": true,
            "path_app_url": "https://sydney.example.com", "wildcard_hostname": "*.syd.example.com",
        ]
        let (model, _) = makePanel(wildcard: "*.apps.example.com", proxyRegion: sydney, savedRegion: ProxyChoice(id: "r-2", auto: false))
        await until { model.canCreateTerminal && !model.workspace.regions.isEmpty }
        #expect(model.workspace.region?.id == "r-2")
        #expect(model.portForwardHost?.url(port: 8080)?.absoluteString == "https://8080--main--dev--jordan.syd.example.com/")
    }

    @Test func terminalLinksToLocalhostOpenTheForwardedPort() async throws {
        let (model, _) = makePanel(wildcard: "*.apps.example.com")
        await until { model.canCreateTerminal && !model.workspace.regions.isEmpty }
        #expect(model.portForwardHost?.url(port: 8080)?.absoluteString == "https://8080--main--dev--jordan.apps.example.com/")
        model.newTerminal()
        let item = try #require(model.activeTerminal)
        let host = try #require(model.host(for: item))
        var opened: [String] = []
        host.openLink = { opened.append($0.absoluteString) }
        host.open(link: "http://localhost:5173/app?x=1")
        host.open(link: "https://github.com/coder/coder")
        #expect(opened == ["https://5173--main--dev--jordan.apps.example.com/app?x=1", "https://github.com/coder/coder"])

        let (noWildcard, _) = makePanel()
        await until { noWildcard.canCreateTerminal && !noWildcard.workspace.regions.isEmpty }
        #expect(noWildcard.portForwardHost == nil)
        noWildcard.newTerminal()
        let plainItem = try #require(noWildcard.activeTerminal)
        let plain = try #require(noWildcard.host(for: plainItem))
        opened = []
        plain.openLink = { opened.append($0.absoluteString) }
        plain.open(link: "http://localhost:5173/app")
        #expect(opened == ["http://localhost:5173/app"])
    }

    @Test func browserNeedsAHealthyAgentBrowserApp() async {
        let (model, _) = makePanel(apps: [
            app(id: "b", slug: "agent-browser", health: "healthy"),
            app(id: "web", slug: "code-server", displayName: "VS Code", health: "healthy"),
        ])
        await until { model.browserURL != nil }
        #expect(model.browserURL?.absoluteString == "https://coder.example.com/@jordan/dev.main/apps/agent-browser/")
        #expect(model.apps.map(\.label) == ["VS Code"])

        let (unhealthy, _) = makePanel(apps: [app(id: "b", slug: "agent-browser", health: "unhealthy")])
        await until { unhealthy.agent != nil }
        #expect(unhealthy.browserURL == nil)
    }

    @Test func startThatChangesTheAgentRefetchesTheChatBinding() async throws {
        let cache = QueryCache()
        let chatAgent = LockedValue(agentID)
        let fetches = CallBox()
        let chatID = makeChat().id
        let chatKey = QueryKey.chatEntity(chatID: chatID)
        cache.setData(chatKey, as: Chat.self) { _ in makeChat(extra: ["workspace_id": workspaceID, "agent_id": agentID]) }
        cache.observe(QueryDefinition(key: chatKey) {
            fetches.append("chat")
            return makeChat(extra: ["workspace_id": workspaceID, "agent_id": chatAgent.value])
        })
        await until { fetches.all.count == 1 }
        let (stream, socket) = AsyncStream<RealtimeEvent>.makeStream()
        let stopped = decodeFixture(Workspace.self, workspaceObject(status: "stopped", transition: "stop"))
        let model = ChatPanelModel(
            chatID: chatID,
            cache: cache,
            summary: ChatSummaryModel(chatID: chatID, cache: cache, fetchEntitlements: { .unlicensed }) { _ in throw URLError(.badURL) },
            git: GitPanelModel(
                chatID: chatID, cache: cache,
                watcher: GitWatcher(service: GitWatchService { _ in AsyncStream { _ in } }),
                preferences: .inMemory()
            ) { _, _ in throw URLError(.badURL) },
            workspace: ChatWorkspaceWatch(service: ChatWorkspaceService(workspace: { _ in stopped }, watch: { _ in stream })),
            terminal: TerminalService(connect: { _, _, _, _ in AsyncStream { _ in } }, reportUsage: { _, _ in }),
            deploymentURL: URL(string: "https://coder.example.com")!,
            preferences: .inMemory()
        )
        let watch = Task { await model.runWorkspaceWatch() }
        defer { watch.cancel() }
        socket.yield(.open)
        await until { model.workspace.workspace?.latestBuild.status == .stopped }
        #expect(model.agent == nil)
        #expect(fetches.all.count == 1)

        // The start build brings up a new agent; a chat read now returns it.
        chatAgent.value = "agent-2"
        let running = workspaceObject(status: "running", transition: "start", agent: "agent-2", build: "build-2")
        let frame = try JSONSerialization.data(withJSONObject: ["type": "data", "data": running])
        socket.yield(.frame(.text(String(decoding: frame, as: UTF8.self))))
        await until { model.agent?.id == "agent-2" }
        #expect(model.isAgentConnected)
        #expect(model.canCreateTerminal)
        #expect(fetches.all.count == 2)
    }
}

@MainActor
@Suite("Chat header workspace name (docs/07 section 6.2)")
struct ChatHeaderWorkspaceTests {
    @Test func workspaceFailureRecoversOnWatchData() async throws {
        let (stream, socket) = AsyncStream<RealtimeEvent>.makeStream()
        let watch = ChatWorkspaceWatch(service: ChatWorkspaceService(
            workspace: { _ in throw URLError(.notConnectedToInternet) }, watch: { _ in stream }
        ))
        let run = Task { await watch.run(workspaceID: workspaceID) }
        defer { run.cancel() }
        socket.yield(.open)
        await until { watch.failedWorkspaceID == workspaceID }
        let data = workspaceObject(status: "running", transition: "start")
        let frame = try JSONSerialization.data(withJSONObject: ["type": "data", "data": data])
        socket.yield(.frame(.text(String(decoding: frame, as: UTF8.self))))
        await until { watch.workspace?.id == workspaceID }
        #expect(watch.failedWorkspaceID == nil)
    }

    @Test("The name follows an attach, a detach and a rollback, and never shows the previous workspace")
    func nameFollowsBinding() async throws {
        let cache = QueryCache()
        let chatKey = QueryKey.chatEntity(chatID: makeChat().id)
        func bind(_ id: String?) {
            cache.setData(chatKey, as: Chat.self) { _ in makeChat(extra: id.map { ["workspace_id": $0] } ?? [:]) }
        }
        bind("ws-1")
        let names = ["ws-1": "dev", "ws-2": "quota-api"]
        let watch = ChatWorkspaceWatch(service: ChatWorkspaceService(
            workspace: { id in decodeFixture(Workspace.self, workspaceObject(status: "running", transition: "start", extra: ["id": id, "name": names[id]!])) },
            watch: { _ in AsyncStream { $0.yield(.open) } }
        ))
        let chatID = makeChat().id
        let model = ChatPanelModel(
            chatID: chatID,
            cache: cache,
            summary: ChatSummaryModel(chatID: chatID, cache: cache, fetchEntitlements: { .unlicensed }) { _ in throw URLError(.badURL) },
            git: GitPanelModel(
                chatID: chatID, cache: cache,
                watcher: GitWatcher(service: GitWatchService { _ in AsyncStream { _ in } }),
                preferences: .inMemory()
            ) { _, _ in throw URLError(.badURL) },
            workspace: watch,
            terminal: TerminalService(connect: { _, _, _, _ in AsyncStream { _ in } }, reportUsage: { _, _ in }),
            deploymentURL: URL(string: "https://coder.example.com")!,
            preferences: .inMemory()
        )
        // The app restarts the watch whenever the bound workspace changes.
        var run = Task { await model.runWorkspaceWatch() }
        await until { model.workspaceName == "dev" }

        bind("ws-2")
        #expect(model.workspaceName == nil)
        run.cancel()
        run = Task { await model.runWorkspaceWatch() }
        await until { model.workspaceName == "quota-api" }

        bind(nil)
        #expect(model.workspaceName == nil)

        bind("ws-2")
        #expect(model.workspaceName == "quota-api")
        run.cancel()
    }
}

@MainActor
@Suite("Workspace pill menu (docs/07 section 6.2)")
struct WorkspacePillTests {
    private func status(_ build: String, lifecycle: String = "ready", healthy: Bool = true, queue: (Int, Int) = (0, 0)) -> WorkspacePillStatus {
        let object = workspaceObject(
            status: build, transition: "start", extra: healthy ? [:] : ["health": ["healthy": false, "failing_agents": ["agent-1"]]],
            lifecycle: lifecycle, queue: queue
        )
        let workspace = decodeFixture(Workspace.self, object)
        return WorkspacePillStatus(workspace: workspace, agent: workspaceAgents(workspace).first)
    }

    private func workspaceAgents(_ workspace: Workspace) -> [WorkspaceAgent] {
        workspace.latestBuild.resources.flatMap { $0.agents ?? [] }
    }

    @Test("The status follows the build, then the agent's lifecycle, then health")
    func statusLabels() {
        #expect(status("running").kind == .success)
        #expect(status("running").label == "Workspace running")
        #expect(status("running", lifecycle: "starting").text == "Preparing")
        #expect(status("running", lifecycle: "starting").kind == .active)
        #expect(status("running", lifecycle: "start_timeout").text == "Startup failed")
        #expect(status("running", lifecycle: "start_error").kind == .warning)
        #expect(status("stopped").kind == .inactive)
        #expect(status("failed").kind == .error)
        #expect(status("deleting").kind == .danger)
        #expect(status("pending").text == "Pending")
        #expect(status("pending", queue: (3, 5)).label == "Workspace position in queue: 3")
        let unhealthy = status("running", healthy: false)
        #expect(unhealthy.kind == .warning)
        #expect(unhealthy.label == "Workspace running (unhealthy)")
    }

    @Test func overviewPrioritizesFailuresThenImminentStopsThenPreparing() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var workspace = decodeFixture(Workspace.self, workspaceObject(
            status: "running", transition: "start", extra: ["health": ["healthy": false, "failing_agents": [agentID]]],
            agentStatus: "connecting"
        ))
        var agent = workspaceAgents(workspace)[0]
        func text() -> String { WorkspacePillStatus.overview(workspace: workspace, agent: agent, now: now).text }
        #expect(text() == "Preparing")
        workspace.latestBuild.deadline = Timestamp(date: now.addingTimeInterval(3600))
        #expect(text() == "Preparing")
        workspace.latestBuild.maxDeadline = Timestamp(date: now.addingTimeInterval(7199))
        #expect(text() == "Stops in 1h")
        workspace.latestBuild.deadline = Timestamp(date: now.addingTimeInterval(1))
        #expect(text() == "Stops in 1m")
        workspace.health.failingAgents.append("missing")
        #expect(text() == "Unhealthy")
        agent.lifecycleState = .startTimeout
        #expect(text() == "Startup failed")
        workspace.latestBuild.status = .stopped
        #expect(text() == "Stopped")
        workspace.latestBuild.status = .running
        workspace.health.healthy = true
        agent.lifecycleState = .ready
        workspace.latestBuild.deadline = Timestamp(date: now)
        #expect(text() == "Stopping")
    }

    @Test("Copy SSH command uses the agent, workspace, owner and the deployment's suffix")
    func sshCommand() async {
        let (model, _) = makePanel(sshSuffix: "coder")
        await until { model.sshCommand != nil }
        #expect(model.sshCommand == "ssh main.dev.jordan.coder")

        let (noSuffix, _) = makePanel(sshSuffix: "")
        await until { noSuffix.agent != nil }
        #expect(noSuffix.sshCommand == nil)
    }

    @Test("Shared ports leave the listening list, other agents' shares are dropped, HTTPS gets the s suffix")
    func ports() async {
        let (model, _) = makePanel(
            displayApps: ["web_terminal", "port_forwarding_helper"],
            wildcard: "*.apps.example.com",
            portShares: [
                ["workspace_id": "ws-1", "agent_name": "main", "port": 3000, "share_level": "organization", "protocol": "https"],
                ["workspace_id": "ws-1", "agent_name": "other", "port": 9000, "share_level": "public", "protocol": "http"],
            ]
        )
        await until { model.canShowPorts }
        #expect(model.pillPortCount == nil)
        await model.refreshPillPorts()
        #expect(model.pillPortCount == 1)
        await until { !model.pillSharedPorts.isEmpty }
        #expect(model.pillListeningPorts.isEmpty)
        #expect(model.pillSharedPorts.map(\.port) == [3000])
        #expect(model.pillSharedPorts.first?.detail == "Organization")
        #expect(model.pillSharedPorts.first?.url?.absoluteString == "https://3000s--main--dev--jordan.apps.example.com/")
        #expect(!model.pillHasNoPorts)
    }

    @Test("The pill reads the shares the Ports sheet changes, through the shared cache key")
    func pillReadsSharedPortCache() async throws {
        let (model, _) = makePanel(
            displayApps: ["web_terminal", "port_forwarding_helper"],
            wildcard: "*.apps.example.com",
            portShares: [["workspace_id": "ws-1", "agent_name": "main", "port": 3000, "share_level": "organization", "protocol": "https"]]
        )
        await until { model.canShowPorts }
        await model.refreshPillPorts()
        await until { model.pillSharedPorts.map(\.port) == [3000] }
        let changed = decodeFixture(WorkspaceAgentPortShares.self, ["shares": [
            ["workspace_id": "ws-1", "agent_name": "main", "port": 3000, "share_level": "public", "protocol": "http"],
        ]])
        model.cache.setData(.workspacePortShares(workspaceID: "ws-1"), as: WorkspaceAgentPortShares.self) { _ in changed }
        #expect(model.pillSharedPorts.first?.detail == "Public")
        #expect(model.pillSharedPorts.first?.url?.absoluteString == "https://3000--main--dev--jordan.apps.example.com/")
    }

    @Test("The pill's listening ports use the workspace's listening protocol")
    func pillListeningPortsUseProtocol() async {
        let preference = PortProtocolPreference(read: { _ in nil }, write: { _, _ in })
        preference.set(.https, workspaceID: "ws-1")
        let (model, _) = makePanel(
            displayApps: ["web_terminal", "port_forwarding_helper"], wildcard: "*.apps.example.com", portPreferences: preference
        )
        await until { model.canShowPorts }
        await model.refreshPillPorts()
        await until { !model.pillListeningPorts.isEmpty }
        #expect(model.pillListeningPorts.first?.url?.absoluteString == "https://3000s--main--dev--jordan.apps.example.com/")
        #expect(model.ports.first?.url?.absoluteString == "https://3000s--main--dev--jordan.apps.example.com/")
    }

    @Test("Manage sharing opens the Ports sheet for the chat's agent, and nothing without port forwarding")
    func manageSharingOpensSheet() async throws {
        let (model, _) = makePanel(displayApps: ["web_terminal", "port_forwarding_helper"], wildcard: "*.apps.example.com")
        await until { model.canShowPorts }
        await model.refreshPillPorts()
        model.showPortsSheet()
        let sheet = try #require(model.portsSheet)
        #expect(sheet.agent.name == "main")
        #expect(sheet.workspace.id == "ws-1")
        #expect(sheet.listeningPorts.map(\.port) == [3000])

        let (plain, _) = makePanel()
        await until { plain.agent != nil }
        plain.showPortsSheet()
        #expect(plain.portsSheet == nil)
    }

    @Test("Terminal shows the panel's terminal, reopening a closed built-in one")
    func terminal() async {
        let (model, _) = makePanel()
        await until { model.agent != nil }
        #expect(model.hasWebTerminal)
        model.tab = .git
        model.closeTerminal("terminal")
        #expect(model.terminals.isEmpty)
        model.showTerminal()
        #expect(model.tab == .terminal)
        #expect(model.activeTerminal?.id == "terminal")
    }

    @Test("The menu lists every app that is not hidden, the browser included")
    func apps() async {
        let (model, _) = makePanel(apps: [
            app(id: "b", slug: "agent-browser", health: "healthy"),
            app(id: "web", slug: "code-server", displayName: "VS Code", health: "healthy"),
        ])
        await until { model.agent != nil }
        #expect(model.pillApps.map(\.label) == ["agent-browser", "VS Code"])
    }
}

final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

// MARK: - Fixtures

private let workspaceID = "ws-1"
private let agentID = "agent-1"

final class CallBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var all: [String] { lock.withLock { values } }
    func append(_ value: String) { lock.withLock { values.append(value) } }
}

private func app(id: String, slug: String, displayName: String? = nil, command: String? = nil, health: String = "disabled") -> [String: Any] {
    var object: [String: Any] = [
        "id": id, "external": false, "slug": slug, "subdomain": false, "sharing_level": "owner",
        "health": health, "hidden": false, "open_in": "slim-window", "statuses": [],
    ]
    if let displayName { object["display_name"] = displayName }
    if let command { object["command"] = command }
    return object
}

@MainActor
func makePanel(
    chatExtra: [String: Any]? = nil,
    runsWatch: Bool = true,
    status: String = "running",
    transition: String = "start",
    apps: [[String: Any]] = [],
    displayApps: [String] = ["web_terminal"],
    wildcard: String = "",
    workspaceExtra: [String: Any] = [:],
    preferences: PanelPreferences = .inMemory(),
    portShares: [[String: Any]] = [],
    portPreferences: PortProtocolPreference = PortProtocolPreference(read: { _ in nil }, write: { _, _ in }),
    sshSuffix: String? = nil,
    proxyRegion: [String: Any]? = nil,
    savedRegion: ProxyChoice? = nil,
    agentStatus: String = "connected",
    terminal: TerminalService = TerminalService(connect: { _, _, _, _ in AsyncStream { _ in } }, reportUsage: { _, _ in }),
    start: @escaping @Sendable (String, String) async throws -> Void = { _, _ in }
) -> (ChatPanelModel, PanelPreferences) {
    let cache = QueryCache()
    let extra = chatExtra ?? ["workspace_id": workspaceID, "agent_id": agentID]
    let chat = makeChat(extra: extra)
    cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
    let workspace = makeWorkspace(status: status, transition: transition, apps: apps, displayApps: displayApps, extra: workspaceExtra, agentStatus: agentStatus)
    let primary: [String: Any] = [
        "id": "r-1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
        "path_app_url": "https://coder.example.com", "wildcard_hostname": wildcard,
    ]
    let regions = decodeFixture(RegionsResponse.self, ["regions": [primary] + (proxyRegion.map { [$0] } ?? [])])
    let ports = decodeFixture(WorkspaceAgentListeningPortsResponse.self, ["ports": [["process_name": "coderd", "network": "tcp", "port": 3000]]])
    let shares = decodeFixture(WorkspaceAgentPortShares.self, ["shares": portShares])
    let ssh = sshSuffix.map { decodeFixture(SSHConfigResponse.self, ["hostname_prefix": "coder.", "hostname_suffix": $0, "ssh_config_options": [String: String]()]) }
    let watch = ChatWorkspaceWatch(service: ChatWorkspaceService(
        workspace: { _ in workspace },
        watch: { _ in AsyncStream { $0.yield(.open) } },
        regions: { regions },
        listeningPorts: { _ in ports },
        ports: PortsService(portShares: { _ in shares }),
        sshConfig: {
            guard let ssh else { throw URLError(.badURL) }
            return ssh
        },
        start: start
    ), proxies: WorkspaceProxyModel(service: WorkspaceProxyService(regions: { regions }), store: .inMemory(savedRegion)))
    let watcher = GitWatcher(service: GitWatchService { _ in AsyncStream { _ in } })
    let model = ChatPanelModel(
        chatID: chat.id,
        cache: cache,
        summary: ChatSummaryModel(chatID: chat.id, cache: cache, fetchEntitlements: { .unlicensed }) { _ in throw URLError(.badURL) },
        git: GitPanelModel(chatID: chat.id, cache: cache, watcher: watcher, preferences: preferences) { _, _ in throw URLError(.badURL) },
        workspace: watch,
        terminal: terminal,
        deploymentURL: URL(string: "https://coder.example.com")!,
        preferences: preferences,
        portPreferences: portPreferences
    )
    if runsWatch {
        Task { await model.runWorkspaceWatch() }
    }
    return (model, preferences)
}

private func makeWorkspace(status: String, transition: String, apps: [[String: Any]], displayApps: [String], extra: [String: Any], agentStatus: String) -> Workspace {
    decodeFixture(Workspace.self, workspaceObject(status: status, transition: transition, apps: apps, displayApps: displayApps, extra: extra, agentStatus: agentStatus))
}

private func workspaceObject(
    status: String,
    transition: String,
    apps: [[String: Any]] = [],
    displayApps: [String] = ["web_terminal"],
    extra: [String: Any] = [:],
    agent agentID: String = agentID,
    build buildID: String = "build-1",
    lifecycle: String = "ready",
    queue: (position: Int, size: Int) = (0, 0),
    agentStatus: String = "connected"
) -> [String: Any] {
    let stamp = "2026-11-20T10:00:00Z"
    let agent: [String: Any] = [
        "id": agentID, "created_at": stamp, "updated_at": stamp, "status": agentStatus, "lifecycle_state": lifecycle,
        "name": "main", "resource_id": "resource-1", "architecture": "arm64", "environment_variables": [String: String](),
        "operating_system": "linux", "logs_length": 0, "logs_overflowed": false, "version": "v2.29.0", "api_version": "2.0",
        "apps": apps, "connection_timeout_seconds": 120, "troubleshooting_url": "", "subsystems": [],
        "health": ["healthy": true], "display_apps": displayApps, "log_sources": [], "scripts": [],
        "startup_script_behavior": "non-blocking",
    ]
    let job: [String: Any] = [
        "id": "job-1", "created_at": stamp, "status": "succeeded", "file_id": "file-1", "tags": [String: String](),
        "queue_position": queue.position, "queue_size": queue.size, "organization_id": "org-1",
        "initiator_id": "me", "input": [String: Any](), "type": "workspace_build",
        "metadata": ["template_version_name": "", "template_id": "", "template_name": "", "template_display_name": "", "template_icon": ""],
        "logs_overflowed": false,
    ]
    let build: [String: Any] = [
        "id": buildID, "created_at": stamp, "updated_at": stamp, "workspace_id": workspaceID,
        "workspace_name": "dev", "workspace_owner_id": "me", "workspace_owner_name": "jordan",
        "template_version_id": "tv-1", "template_version_name": "v1", "build_number": 1, "transition": transition,
        "initiator_id": "me", "initiator_name": "jordan", "job": job, "reason": "initiator",
        "resources": [[
            "id": "resource-1", "created_at": stamp, "job_id": "job-1", "workspace_transition": transition,
            "type": "docker_container", "name": "main", "hide": false, "icon": "", "daily_cost": 0,
            "agents": status == "running" ? [agent] : [],
        ]],
        "status": status, "daily_cost": 0,
    ]
    var object: [String: Any] = [
        "id": workspaceID, "created_at": stamp, "updated_at": stamp, "owner_id": "me",
        "owner_name": "jordan", "owner_avatar_url": "", "organization_id": "org-1",
        "organization_name": "Coder", "template_id": "t-1", "template_name": "docker", "template_display_name": "Docker",
        "template_icon": "", "template_allow_user_cancel_workspace_jobs": true, "template_active_version_id": "tv-2",
        "template_require_active_version": false, "template_use_classic_parameter_flow": false, "latest_build": build,
        "outdated": false, "name": "dev", "last_used_at": stamp,
        "health": ["healthy": true, "failing_agents": [String]()], "automatic_updates": "never",
        "allow_renames": true, "favorite": false, "is_prebuild": false,
    ]
    object.merge(extra) { $1 }
    return object
}

/// Waits for a condition the model reaches through its own tasks.
@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<1000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("condition not reached", sourceLocation: sourceLocation)
}
