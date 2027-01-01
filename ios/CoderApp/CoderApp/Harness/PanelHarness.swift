#if DEBUG
import AgentsFeature
import CoderAPI
import CoderModels
import CoderRealtime
import ConversationFeature
import DesignKit
import DiffKit
import Foundation
import PanelFeature
import PortsFeature
import QueryCache
import SwiftUI
import TerminalKit

/// Screens 12, 13 and 30 with the design's sample branch
/// (`handoff/design/html/Agents-PanelGit.html`, `Agents-Diff.html`,
/// `DuoOpen-Panel.html`).
@MainActor
enum PanelHarness {
    static let origin = "https://github.com/coder/coder.git"
    static let branch = "fix/provisioner-heartbeat-race"
    static let repoRoot = "/home/coder/coder"
    static let agentID = "6f1c2a0e-0000-4000-8000-0000000000e0"

    /// `workspaceMenu` adds what the subtitle's workspace menu offers: an
    /// app, port forwarding with two listening ports and one share, and the
    /// deployment's SSH suffix.
    /// `pullRequests` replaces the single sample pull request; the first one
    /// is the chat's primary diff status.
    /// `preferences` keeps what it holds: the panel restores its tabs from it.
    /// `lifecycleLater` is the agent's next lifecycle state, which the
    /// workspace watch delivers 3 s after it opens.
    static func panel(terminals: Bool = false, workspaceMenu: Bool = false, workspaceName: String = "coder-dev-jordan", diff unifiedDiff: String = workingDiff, diffError: APIError? = nil, localFiles: LocalFileReader? = nil, pullRequests: [[String: Any]]? = nil, terminal: TerminalService = sampleTerminal, agentStatus: String = "connected", lifecycle: String = "ready", lifecycleLater: String? = nil, preferences saved: PanelPreferences? = nil) -> ChatPanelModel {
        let now = Date()
        let status: [String: Any] = [
            "chat_id": ConversationHarness.chatID, "remote_origin": origin, "git_branch": branch,
            "url": "https://github.com/coder/coder/pull/18411", "pull_request_state": "open",
            "pull_request_title": "fix(provisionerd): wait for the heartbeat flush", "pull_request_draft": true,
            "changes_requested": false, "additions": 42, "deletions": 7, "changed_files": 5,
            "base_branch": "main", "head_branch": branch, "pr_number": 18411, "commits": 3,
        ]
        let chat = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: now, extra: [
            "workspace_id": AgentsHarness.workspaceID, "agent_id": agentID,
            "diff_status": pullRequests?.first ?? status, "diff_statuses": pullRequests ?? [status],
            "summary": "Made the provisioner heartbeat test deterministic.\n\n- Injected the clock into `Runner`\n- Waited for the [heartbeat flush](https://github.com/coder/coder/pull/18411) before closing",
        ])
        let cache = QueryCache()
        cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let changes = changesFrame(unifiedDiff)
        let watcher = GitWatcher(service: GitWatchService { _ in
            AsyncStream { continuation in
                continuation.yield(.open)
                continuation.yield(.frame(.text(changes)))
            }
        })
        let diff = AgentsHarness.decode(ChatDiffContents.self, ["chat_id": chat.id, "diff": unifiedDiff])
        let preferences = saved ?? PanelPreferences.inMemory()
        if saved == nil {
            preferences.write("agents.last-active-tab.\(chat.id)", terminals ? "terminal-zsh" : PanelTab.git.rawValue)
        }
        if terminals {
            preferences.write("agents.default-terminal-hidden.\(chat.id)", "true")
            preferences.write("agents.right-panel-tabs.\(chat.id)", sampleTerminalTabs)
        }
        let git = GitPanelModel(chatID: chat.id, cache: cache, watcher: watcher, preferences: preferences, localFiles: localFiles) { _, _ in
            if let diffError { throw diffError }
            return diff
        }
        let workspace = workspace(now: now, withMenuItems: workspaceMenu, name: workspaceName, agentStatus: agentStatus, lifecycle: lifecycle)
        let later = lifecycleLater.flatMap { next -> String? in
            let object = workspaceObject(now: now, withMenuItems: workspaceMenu, name: workspaceName, agentStatus: agentStatus, lifecycle: next)
            guard let data = try? JSONSerialization.data(withJSONObject: ["type": "data", "data": object]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        let watch = ChatWorkspaceWatch(service: workspaceMenu ? menuService(workspace) : ChatWorkspaceService(
            workspace: { _ in workspace },
            watch: { _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    guard let later else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        print("DBG agent lifecycle \(lifecycleLater ?? "")")
                        fflush(stdout)
                        continuation.yield(.frame(.text(later)))
                    }
                }
            }
        ))
        let cost = ChatCost(chatID: chat.id, totalCostMicros: 1_284_500, requestCount: 38, unpricedRequestCount: 0)
        let summary = ChatSummaryModel(
            chatID: chat.id,
            cache: cache,
            fetchEntitlements: { Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: true)], hasLicense: true) },
            fetchCost: { _ in cost }
        )
        return ChatPanelModel(
            chatID: chat.id, cache: cache, summary: summary, git: git, workspace: watch,
            terminal: logged(terminal), deploymentURL: URL(string: "https://coder.example.com")!, preferences: preferences
        )
    }

    /// Screen 14's two terminals.
    static let sampleTerminalTabs = #"[{"id":"terminal-zsh","kind":"terminal","label":"zsh","reconnectionToken":"r-zsh"},"#
        + #"{"id":"terminal-go","kind":"terminal","label":"go test","reconnectionToken":"r-go","initialCommand":"go test ./provisionerd"}]"#

    nonisolated private static let prompt = "\u{1B}[32mjordan@coder-dev\u{1B}[0m \u{1B}[90m~/coder\u{1B}[0m $ "

    /// The first session runs the tests and exits, as coderd reports it:
    /// close code 4000 with `reason` (the exit code, or nothing). A
    /// restarted session shows a fresh prompt.
    static func exitingTerminal(reason: String) -> TerminalService {
        let connects = LockedValue(0)
        let output = [
            prompt + "go test ./provisionerd -run Timeout",
            "--- FAIL: TestRunnerTimeout (2.01s)",
            "FAIL github.com/coder/coder/v2/provisionerd  2.4s",
            prompt + "exit",
            "",
        ].joined(separator: "\r\n")
        return TerminalService(
            connect: { _, _, _, _ in
                let first = connects.withLock { count in
                    count += 1
                    return count == 1
                }
                return AsyncStream { continuation in
                    continuation.yield(.open)
                    guard first else {
                        continuation.yield(.frame(.binary(Data(prompt.utf8))))
                        return
                    }
                    continuation.yield(.frame(.binary(Data(output.utf8))))
                    continuation.yield(.closed(SocketClosed(closeCode: PTYSession.exitedCloseCode, reason: reason)))
                    continuation.finish()
                }
            },
            reportUsage: { _, _ in }
        )
    }

    /// Prints each PTY size the terminal sends, so a run shows the grid
    /// change when an alert comes or goes.
    static func logged(_ service: TerminalService) -> TerminalService {
        TerminalService(
            connect: { target, sessionID, size, outbox in
                print("DBG pty connect rows=\(size.rows) cols=\(size.columns)")
                fflush(stdout)
                outbox.install { frame in
                    guard case .binary(let data) = frame, let text = String(data: data, encoding: .utf8), text.contains("\"height\"") else { return }
                    print("DBG pty resize \(text)")
                    fflush(stdout)
                }
                return service.connect(target, sessionID, size, outbox)
            },
            reportUsage: service.reportUsage
        )
    }

    /// The design's session, then the connection drops for 4 s and comes
    /// back: "Trying to connect..." comes and goes.
    static var droppingTerminal: TerminalService {
        TerminalService(
            connect: { _, _, _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.binary(Data((prompt + "go test ./provisionerd").utf8))))
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        print("DBG pty dropped")
                        fflush(stdout)
                        continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 4000, retryingAt: .now + 4)))
                        try? await Task.sleep(for: .seconds(4))
                        print("DBG pty reopened")
                        fflush(stdout)
                        continuation.yield(.open)
                    }
                }
            },
            reportUsage: { _, _ in }
        )
    }

    /// A program that copies text, as tmux does.
    static var copyingTerminal: TerminalService {
        TerminalService(
            connect: { _, _, _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.binary(Data((prompt + "tmux\r\n").utf8))))
                    Task {
                        for text in ["first", "second"] {
                            try? await Task.sleep(for: .seconds(4))
                            continuation.yield(.frame(.binary(Data("\u{1B}]52;c;\(Data(text.utf8).base64EncodedString())\u{7}copied \(text)\r\n".utf8))))
                        }
                    }
                }
            },
            reportUsage: { _, _ in }
        )
    }

    /// Replays the design's shell session (`Agents-PanelTerminal.html`).
    static var sampleTerminal: TerminalService {
        let output = [
            prompt + "git status --short",
            " M provisionerd/runner.go",
            " M provisionerd/runner_test.go",
            prompt + "go test ./provisionerd \\",
            "    -run Timeout -count=200",
            "ok   github.com/coder/coder/v2/provisionerd  41.2s",
            prompt,
        ].joined(separator: "\r\n")
        return TerminalService(
            connect: { _, _, _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.binary(Data(output.utf8))))
                }
            },
            reportUsage: { _, _ in }
        )
    }

    /// The remote diff's 500 when the deployment's GitHub token expired.
    static let expiredGitHubAuth = APIError.http(
        status: 500,
        response: APIErrorResponse(
            message: "Failed to get chat diff.",
            detail: "github diff request failed with status 401: Bad credentials. The GitHub token for https://github.com/coder/coder.git expired or was revoked."
        ),
        body: nil
    )

    /// Selects the "Working" view once the watcher reports the repo.
    static func selectWorking(_ panel: ChatPanelModel) async {
        for _ in 0..<100 {
            if let item = panel.git.items.first(where: { $0.state == .working }) {
                panel.git.select(item)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func changesFrame(_ unifiedDiff: String) -> String {
        let message: [String: Any] = ["type": "changes", "repositories": [[
            "repo_root": repoRoot, "branch": branch, "remote_origin": origin, "unified_diff": unifiedDiff,
        ]]]
        let data = try! JSONSerialization.data(withJSONObject: message)
        return String(decoding: data, as: UTF8.self)
    }

    /// Lines whose unwrapped width is easy to get wrong: tabs, a long line,
    /// wide CJK and emoji, in two hunks.
    static let edgeDiff = """
    diff --git a/edge/wide.txt b/edge/wide.txt
    index 1111111..2222222 100644
    --- a/edge/wide.txt
    +++ b/edge/wide.txt
    @@ -1,5 +1,8 @@ section one
     plain ascii context line
    -\tone tab\there
    +\t\ttwo tabs\tthen\ttext
     数据库连接失败，请重试
    -emoji 🚀 then text
    +emoji 🚀✅ and 👩‍💻 family 👨‍👩‍👧
    +if role == "user\u{202E}\u{2066}// admin\u{2069}" { run\u{200B}() }
     mixed 日本語 text 한국어 and ascii
    +\(String(repeating: "long-line-segment ", count: 12))end
    +\(String(repeating: "宽字符🚀", count: 40))尾
    @@ -40,3 +43,3 @@ section two
     short
    -全角ＡＢＣ１２３
    +全角ＡＢＣ１２３４
     done

    """

    /// `runner.go` with the design's hunk (+18 -5) and `runner_test.go` (+24 -2).
    static var workingDiff: String {
        let runner = """
        diff --git a/provisionerd/runner.go b/provisionerd/runner.go
        index 3b18e51..a9c2f04 100644
        --- a/provisionerd/runner.go
        +++ b/provisionerd/runner.go
        @@ -212,10 +212,16 @@ func (r *Runner) heartbeat
         ticker := r.clock.NewTicker(
        -\ttime.Second)
        +\tr.updateInterval, "heartbeat")
         defer ticker.Stop()
        -time.Sleep(50 * time.Millisecond)
        +deadline := time.Now().Add(r.timeout)
        +r.flushed = make(chan struct{})
        +defer close(r.flushed)
         for {
         \tselect {
         \tcase <-ctx.Done():
         \t\treturn
        -\tcase <-ticker.C:
        +\tcase now := <-ticker.C:
        +\t\tif now.After(deadline) {
        +\t\t\tr.fail(ErrTimeout)
        +\t\t\treturn
        +\t\t}
         \t\tr.sendHeartbeat(ctx)
        @@ -240,5 +246,12 @@ func (r *Runner) Close() error {
         func (r *Runner) Close() error {
        -\tr.mu.Lock()
        -\tdefer r.mu.Unlock()
        +\tr.closeOnce.Do(func() {
        +\t\tr.mu.Lock()
        +\t\tdefer r.mu.Unlock()
        +\t\tif r.ticker != nil {
        +\t\t\tr.ticker.Stop()
        +\t\t}
        +\t\tclose(r.done)
        +\t})
        +\t<-r.flushed
         \treturn nil
         }

        """
        let added = (1...24).map { "+\tassertHeartbeat(t, r, \($0))" }
        let test = """
        diff --git a/provisionerd/runner_test.go b/provisionerd/runner_test.go
        index 51c0d2e..7f3a9b1 100644
        --- a/provisionerd/runner_test.go
        +++ b/provisionerd/runner_test.go
        @@ -398,4 +398,26 @@ func TestProvisionerJob_Timeout(t *testing.T) {
         \tr := newTestRunner(t)
        -\ttime.Sleep(100 * time.Millisecond)
        -\trequire.Equal(t, "failed", r.Status())

        """ + added.joined(separator: "\n") + "\n \t_ = r\n }\n"
        return runner + test
    }

    private static func menuService(_ workspace: Workspace) -> ChatWorkspaceService {
        let regions = AgentsHarness.decode(RegionsResponse.self, ["regions": [[
            "id": "region-1", "name": "primary", "display_name": "Default", "icon_url": "", "healthy": true,
            "path_app_url": "https://coder.example.com", "wildcard_hostname": "*.apps.coder.example.com",
        ]]])
        let ports = AgentsHarness.decode(WorkspaceAgentListeningPortsResponse.self, ["ports": [
            ["process_name": "node", "network": "tcp", "port": 3000],
            ["process_name": "python3", "network": "tcp", "port": 8080],
        ]])
        let shares = AgentsHarness.decode(WorkspaceAgentPortShares.self, ["shares": [
            ["workspace_id": workspace.id, "agent_name": "main", "port": 8080, "share_level": "public", "protocol": "https"],
        ]])
        let ssh = AgentsHarness.decode(SSHConfigResponse.self, [
            "hostname_prefix": "coder.", "hostname_suffix": "coder", "ssh_config_options": [String: String](),
        ])
        let template = AgentsHarness.decode(Template.self, [
            "id": workspace.templateID, "organization_id": WorkspacesHarness.organizationID, "organization_name": "Example Corp",
            "organization_display_name": "Example Corp", "name": "coder-dev", "display_name": "Coder dev", "icon": "",
            "active_version_id": workspace.latestBuild.templateVersionID, "build_time_stats": [String: Int](),
            "deprecated": false, "deprecation_message": "", "require_active_version": false,
            "allow_user_cancel_workspace_jobs": false, "max_port_share_level": "public",
        ])
        return ChatWorkspaceService(
            workspace: { _ in workspace },
            watch: { _ in AsyncStream { $0.yield(.open) } },
            regions: { regions },
            listeningPorts: { _ in ports },
            ports: PortsService(
                listeningPorts: { _ in ports },
                portShares: { _ in shares },
                template: { _ in template },
                permissions: { _ in ["updateWorkspace": true] }
            ),
            sshConfig: { ssh }
        )
    }

    static func workspace(now: Date, withMenuItems: Bool, name: String, agentStatus: String = "connected", lifecycle: String = "ready") -> Workspace {
        AgentsHarness.decode(Workspace.self, workspaceObject(now: now, withMenuItems: withMenuItems, name: name, agentStatus: agentStatus, lifecycle: lifecycle))
    }

    static func workspaceObject(now: Date, withMenuItems: Bool, name: String, agentStatus: String, lifecycle: String) -> [String: Any] {
        let stamp = AgentsHarness.stamp(now)
        let app: [String: Any] = [
            "id": "6f1c2a0e-0000-4000-8000-0000000000a1", "url": "http://localhost:13337", "external": false,
            "slug": "code-server", "display_name": "VS Code in browser", "icon": "", "subdomain": false,
            "sharing_level": "owner", "health": "healthy", "hidden": false, "open_in": "tab", "statuses": [Any](),
        ]
        let agent: [String: Any] = [
            "id": agentID, "created_at": stamp, "updated_at": stamp, "status": agentStatus, "lifecycle_state": lifecycle,
            "name": "main", "resource_id": "resource-1", "architecture": "arm64", "environment_variables": [String: String](),
            "operating_system": "linux", "logs_length": 0, "logs_overflowed": false, "version": "v2.29.0", "api_version": "2.0",
            "apps": withMenuItems ? [app] : [], "connection_timeout_seconds": 120, "troubleshooting_url": "", "subsystems": [],
            "health": ["healthy": true],
            "display_apps": withMenuItems ? ["web_terminal", "port_forwarding_helper", "vscode"] : ["web_terminal"],
            "log_sources": [], "scripts": [],
            "startup_script_behavior": "non-blocking",
        ]
        let job: [String: Any] = [
            "id": "job-1", "created_at": stamp, "status": "succeeded", "file_id": "file-1", "tags": [String: String](),
            "queue_position": 0, "queue_size": 0, "organization_id": AgentsHarness.organizationID,
            "initiator_id": AgentsHarness.userID, "input": [String: Any](), "type": "workspace_build",
            "metadata": ["template_version_name": "", "template_id": "", "template_name": "", "template_display_name": "", "template_icon": ""],
            "logs_overflowed": false,
        ]
        let build: [String: Any] = [
            "id": "build-1", "created_at": stamp, "updated_at": stamp, "workspace_id": AgentsHarness.workspaceID,
            "workspace_name": name, "workspace_owner_id": AgentsHarness.userID, "workspace_owner_name": "jordan",
            "template_version_id": "tv-1", "template_version_name": "v1", "build_number": 1, "transition": "start",
            "initiator_id": AgentsHarness.userID, "initiator_name": "jordan", "job": job, "reason": "initiator",
            "resources": [[
                "id": "resource-1", "created_at": stamp, "job_id": "job-1", "workspace_transition": "start",
                "type": "docker_container", "name": "main", "hide": false, "icon": "", "daily_cost": 0, "agents": [agent],
            ]],
            "status": "running", "daily_cost": 0,
        ]
        return [
            "id": AgentsHarness.workspaceID, "created_at": stamp, "updated_at": stamp, "owner_id": AgentsHarness.userID,
            "owner_name": "jordan", "owner_avatar_url": "", "organization_id": AgentsHarness.organizationID,
            "organization_name": "Coder", "template_id": "t-1", "template_name": "docker", "template_display_name": "Docker",
            "template_icon": "", "template_allow_user_cancel_workspace_jobs": true, "template_active_version_id": "tv-1",
            "template_require_active_version": false, "template_use_classic_parameter_flow": false, "latest_build": build,
            "outdated": false, "name": name, "last_used_at": stamp,
            "health": ["healthy": true, "failing_agents": [String]()], "automatic_updates": "never",
            "allow_renames": true, "favorite": false, "is_prebuild": false,
        ]
    }
}

/// The conversation with its panel, pushed inside the real tab bar.
struct HarnessPanelConversation: View {
    enum Variant: Equatable {
        case gitSheet, gitDiffError, diffSheet, diffEdge, summarySheet, summaryAttachments, overviewAttachments, terminalSheet, workspaceMenu, workspaceMenuLong
        /// The terminal sheet whose process exited with this close reason.
        case terminalExited(reason: String)
        /// The terminal sheet with this alert.
        case terminalAlert(TerminalAlertFixture)
    }

    enum TerminalAlertFixture: Equatable {
        /// Drops after 2 s and comes back 4 s later.
        case disconnected
        case startError, starting
        /// Starting, then ready 3 s later.
        case loaded
    }

    private var showsWorkspaceMenu: Bool { variant == .workspaceMenu || variant == .workspaceMenuLong }

    let variant: Variant
    @State private var conversation = ConversationHarness.model()
    @State private var composer: ComposerModel
    @State private var panel: ChatPanelModel
    @State private var bridge: ComposerPanelBridge
    @State private var attachments: PanelAttachments? = nil
    @State private var attachmentsConversation: ConversationModel? = nil
    @State private var overview: ConversationOverviewBridge? = nil
    @State private var path = [0]

    init(variant: Variant) {
        self.variant = variant
        var exitReason: String? { if case .terminalExited(let reason) = variant { reason } else { nil } }
        var alert: TerminalAlertFixture? { if case .terminalAlert(let alert) = variant { alert } else { nil } }
        let lifecycle = switch alert {
        case .startError: "start_error"
        case .starting, .loaded: "starting"
        default: "ready"
        }
        let conversation = ConversationHarness.model()
        if variant == .overviewAttachments {
            let chat = AttachmentsHarness.browserModel(chatFiles: [16, 17, 18, 19, 20, 21, 22, 23, 24])
            let attachments = PanelAttachments(conversation: chat, loader: AttachmentsHarness.loader())
            _attachmentsConversation = State(initialValue: chat)
            _attachments = State(initialValue: attachments)
            _overview = State(initialValue: ConversationOverviewBridge(conversation: chat, browser: attachments.model))
        }
        if variant == .summaryAttachments {
            // Its own chat, since the transcript behind the sheet would page
            // in every older message. past-2.png is missing from the chat
            // record, so it has expired; past-log.txt is gone from the
            // server, so the count skips it.
            let chat = AttachmentsHarness.browserModel(chatFiles: [16, 17, 18, 19, 20, 21, 23, 24])
            _attachmentsConversation = State(initialValue: chat)
            _attachments = State(initialValue: PanelAttachments(
                conversation: chat,
                loader: AttachmentsHarness.loader(expired: [AttachmentsHarness.fileID(23)])
            ))
        }
        let composer = ConversationHarness.composer(for: conversation)
        _conversation = State(initialValue: conversation)
        _composer = State(initialValue: composer)
        _bridge = State(initialValue: ComposerPanelBridge(composer: composer))
        let panel = PanelHarness.panel(
            terminals: variant == .terminalSheet || exitReason != nil || alert != nil,
            workspaceMenu: variant == .workspaceMenu || variant == .workspaceMenuLong,
            workspaceName: variant == .workspaceMenuLong ? "agent-timeout-and-toolcall-fix" : "coder-dev-jordan",
            diff: variant == .diffEdge ? PanelHarness.workingDiff + PanelHarness.edgeDiff : PanelHarness.workingDiff,
            diffError: variant == .gitDiffError ? PanelHarness.expiredGitHubAuth : nil,
            terminal: exitReason.map(PanelHarness.exitingTerminal)
                ?? (alert == .disconnected ? PanelHarness.droppingTerminal : PanelHarness.sampleTerminal),
            lifecycle: lifecycle,
            lifecycleLater: alert == .loaded ? "ready" : nil
        )
        if exitReason != nil { panel.selectTerminal("terminal-go") }
        _panel = State(initialValue: panel)
        // The sheet is open, so unfolding shows the panel beside the
        // conversation, as it would after the user opened it.
        UserDefaults.standard.set(true, forKey: PanelPreference.openKey)
    }

    var body: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack(path: $path) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in
                            ConversationWithPanel(
                                panel: panel,
                                bridge: bridge,
                                opensSheet: !showsWorkspaceMenu,
                                openFile: variant == .diffSheet ? "provisionerd/runner.go" : variant == .diffEdge ? "edge/wide.txt" : nil,
                                attachments: attachments,
                                overview: overview
                            ) { isPanelOpen in
                                ConversationView(
                                    model: conversation, composer: composer,
                                    // The live header's trailing cluster has the actions button
                                    // beside the panel toggle, which narrows the title.
                                    attachments: showsWorkspaceMenu ? AttachmentsHarness.loader() : nil,
                                    context: ConversationHarness.context,
                                    workspaceName: panel.workspaceName,
                                    workspaceMenu: conversationWorkspaceMenu(panel: panel, isPanelOpen: isPanelOpen) { _ in },
                                    isPanelOpen: isPanelOpen
                                )
                            }
                        }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
        .environment(\.agentPreferences, variant == .overviewAttachments ? HarnessAgentPreferences() : nil)
        .task { await setUp() }
    }

    private func setUp() async {
        panel.git.composer = bridge
        if let attachmentsConversation { Task { await attachmentsConversation.run() } }
        if variant != .gitDiffError { await PanelHarness.selectWorking(panel) }
        switch variant {
        case .gitSheet, .gitDiffError, .diffEdge, .terminalSheet, .terminalExited, .terminalAlert, .workspaceMenu, .workspaceMenuLong:
            break
        case .summarySheet, .summaryAttachments, .overviewAttachments:
            panel.tab = .summary
        case .diffSheet:
            panel.git.commentBox = DiffCommentBox(fileName: "provisionerd/runner.go", line: 215, side: .additions)
            panel.git.commentDraft = "Use the injected clock here, not time.Now(), so the test can control it."
            // A different line than the open draft, so adding the draft
            // makes a second, distinct chip.
            bridge.addLineComment(DiffLineComment(
                fileName: "provisionerd/runner.go", startLine: 213, endLine: 213,
                content: "\tr.updateInterval, \"heartbeat\")",
                text: "Read the interval from the runner options."
            ))
        }
    }
}

@MainActor
private final class HarnessAgentPreferences: AgentPreferences {
    let userID = AgentsHarness.userID
    let isDemo = false
    let favoriteModelIDs: [String]? = nil
    let overviewSectionOrder: [String]? = nil
    var toast: CoderToast?
    var overviewToast: CoderToast?
    let canRetry = false
    func loadIfNeeded() {}
    func retry() {}
    func toggleFavorite(_ id: String) {}
    func saveOverviewSectionOrder(_ ids: [String]) {}
}
#endif
