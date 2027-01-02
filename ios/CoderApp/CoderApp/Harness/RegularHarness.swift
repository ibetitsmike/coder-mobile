#if DEBUG
import AgentsFeature
import CoderAuth
import CoderNotifications
import ConversationFeature
import DesignKit
import PanelFeature
import ProjectsFeature
import QueryCache
import SettingsFeature
import SwiftUI
import UsageKit
import TerminalKit
import WorkspacesFeature

/// `-CoderBarNeedsYou YES` puts a number on Agents, `-CoderListScroll middle` or `end` scrolls the list.
@MainActor
enum HarnessWideList {
    static var needsYou: Int { UserDefaults.standard.bool(forKey: "CoderBarNeedsYou") ? 1 : 0 }

    static func scroll() async {
        guard let place = UserDefaults.standard.string(forKey: "CoderListScroll") else { return }
        func lists(in view: UIView) -> [UICollectionView] {
            (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists(in:))
        }
        // The rows get their heights only on the way, so the end moves.
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(250))
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let list = windows.flatMap(lists(in:)).min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
            else { continue }
            let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            list.contentOffset.y = place == "end" ? end : (end / 2).rounded()
        }
    }
}

/// The panel's widths while the probe runs (`-CoderAutoToggleSidebar`).
@MainActor
enum PanelLayoutProbe {
    static var widths: Set<Int> = []
}

/// Screens 29 to 32, the opened Duo: the regular shell's frame and panes
/// (`RegularShellFrame`, `TwoPane`) over the same fixtures as the compact
/// screens.
struct HarnessRegular: View {
    enum Variant { case chats, panel, overview, project, workspaces, settings }

    let variant: Variant
    @State private var selection: SignedInShell.TabID
    @State private var agents: AgentsListModel
    @State private var chatActions: ChatActionsModel
    @State private var conversation: ConversationModel
    @State private var composer: ComposerModel
    @State private var panel: ChatPanelModel
    @State private var bridge: ComposerPanelBridge
    @State private var projects: ProjectsListModel
    /// The project open beside the list; tapping a row opens it.
    @State private var project: ProjectPageModel?
    @State private var projectColumnState = ProjectColumnState()
    @State private var projectsCache: QueryCache
    @State private var projectsService: ProjectsService
    @State private var workspaces: WorkspacesListModel
    @State private var workspaceActions: WorkspaceActionsModel
    @State private var workspaceBatch: WorkspaceBatchModel?
    @State private var settings = SettingsHarness.model()
    @State private var settingsRoute: SettingsView.Route?
    @State private var requireBiometry = true
    private let workspacesService: WorkspacesService
    private let attachments: AttachmentLoader?
    private let context: ToolPresentationContext
    private let workspaceName: String
    private let overview: OverviewHarness.Fixture?

    @State private var voiceMode: VoiceModeModel?
    @State private var sidebarHidden = false
    @SceneStorage(PanelPreference.openKey) private var prefersPanelOpen = false
    @SceneStorage(PanelPreference.expandedKey) private var isPanelExpanded = false
    private let usage: UsageIndicatorModel?
    private let startupLogs: HarnessStartupLogs?
    private let sharing: HarnessSharing?
    private let ports: HarnessPorts?
    private let builds: HarnessBuilds?
    private let notices: HarnessNotices?
    private let batch: HarnessBatch?
    private let offersAutomations: Bool
    private let projectSearch: ProjectsHarness.Search?

    /// `conversation` and `composer` put a conversation harness screen in
    /// the shell; without them the variant shows the design's sample.
    /// `voice` opens voice mode in that state over the chat.
    init(
        variant: Variant,
        conversation: ConversationModel? = nil,
        composer: ComposerModel? = nil,
        attachments: AttachmentLoader? = nil,
        context: ToolPresentationContext = ConversationHarness.context,
        workspaceName: String = "coder-dev-jordan",
        voice: VoiceModeHarness.State? = nil,
        usage: UsageIndicatorModel? = nil,
        overview: OverviewHarness.Fixture? = nil,
        agents: AgentsListModel? = nil,
        settingsRoute: SettingsView.Route? = nil,
        startupLogs: HarnessStartupLogs? = nil,
        sharing: HarnessSharing? = nil,
        ports: HarnessPorts? = nil,
        builds: HarnessBuilds? = nil,
        notices: HarnessNotices? = nil,
        batch: HarnessBatch? = nil,
        panel: ChatPanelModel? = nil,
        offersAutomations: Bool = false,
        projectSearch: ProjectsHarness.Search? = nil
    ) {
        _ = Self.setsRail
        self.variant = variant
        self.offersAutomations = offersAutomations
        self.projectSearch = projectSearch
        self.batch = batch
        self.builds = builds
        self.notices = notices
        self.startupLogs = startupLogs
        self.sharing = sharing
        self.ports = ports
        _agents = State(initialValue: agents ?? AgentsHarness.model())
        self.overview = overview
        self.usage = usage
        _settingsRoute = State(initialValue: settingsRoute)
        let tab: SignedInShell.TabID = switch variant {
        case .workspaces: .workspaces
        case .settings: .settings
        case .project: .projects
        default: UserDefaults.standard.string(forKey: "CoderInitialTab").flatMap(SignedInShell.TabID.init) ?? .agents
        }
        _selection = State(initialValue: tab)
        let conversation = conversation ?? voice.map(VoiceModeHarness.conversation) ?? ConversationHarness.model(queued: false)
        let composer = composer ?? voice.map { VoiceModeHarness.composer($0, conversation) } ?? ConversationHarness.composer(for: conversation)
        _voiceMode = State(initialValue: voice.map { VoiceModeHarness.voiceMode($0, conversation, composer) })
        self.attachments = attachments
        self.context = context
        self.workspaceName = workspaceName
        _conversation = State(initialValue: conversation)
        _composer = State(initialValue: composer)
        _bridge = State(initialValue: ComposerPanelBridge(composer: composer))
        _panel = State(initialValue: panel ?? overview?.panel ?? PanelHarness.panel())
        _prefersPanelOpen = SceneStorage(wrappedValue: variant == .panel || variant == .overview, PanelPreference.openKey)

        let projectsCache = QueryCache()
        let projectsService = ProjectsHarness.service(search: projectSearch ?? .results)
        let known = ProjectsHarness.knownChats()
        _projects = State(initialValue: ProjectsListModel(
            cache: projectsCache, service: projectsService, currentUserID: ProjectsHarness.userID, knownChats: { known },
            pins: ProjectsHarness.pins(cache: projectsCache)
        ))
        let project = ProjectPageModel(
            projectID: ProjectsHarness.platformID, cache: projectsCache, service: projectsService, currentUserID: ProjectsHarness.userID
        )
        if projectSearch != nil { project.search.setText("auth") }
        _project = State(initialValue: project)
        _projectsCache = State(initialValue: projectsCache)
        _projectsService = State(initialValue: projectsService)
        _chatActions = State(initialValue: AgentsHarness.actions(cache: projectsCache))

        var service = WorkspacesHarness.service(now: .now)
        sharing?.apply(to: &service)
        ports?.apply(to: &service)
        builds?.apply(to: &service)
        notices?.apply(to: &service)
        batch?.apply(to: &service)
        let cache = QueryCache()
        let list = WorkspacesListModel(cache: cache, service: service, canUseAgents: true)
        list.setQuery("owner:me")
        _workspaces = State(initialValue: list)
        let actions = WorkspaceActionsModel(
            cache: cache,
            service: service,
            deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false,
            currentUserID: AgentsHarness.userID,
            terminalService: PanelHarness.sampleTerminal
        )
        _workspaceActions = State(initialValue: actions)
        _workspaceBatch = State(initialValue: batch.map { _ in WorkspaceBatchModel(list: list, actions: actions) })
        workspacesService = service
    }

    @Environment(\.windowWidth) private var windowWidth
    /// Stored as in `SignedInShell`, so that the rail moves here as it does in the app.
    @AppStorage("shell.railOpen") private var isRailOpen = true
    private static let setsRail: Void = UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "CoderRailClosed"), forKey: "shell.railOpen")

    var body: some View {
        RegularShellFrame(
            tabs: BottomBarTab.allCases, selection: BottomBarTab.allCases.first { $0.id == selection },
            needsYou: HarnessWideList.needsYou, isRailOpen: $isRailOpen, isReplacedByPanel: panelReplacesList || isFullPreview,
            showList: sidebarHidden ? { toggleSidebar() } : nil,
            create: ShellCreate(title: "New chat", icon: .newChat, action: {}), isFullPreview: isFullPreview, onSelect: { selection = $0.id }
        ) { pill } content: { content }
        .task { await usage?.observe(username: UsageHarness.username) }
        .environment(\.selectedChatID, agents.activeChatID)
        .chatActionsPresentations(chatActions)
        .task { await setUp() }
        .task { await HarnessWideList.scroll() }
        .task { await toggleSidebarForProbe() }
    }

    /// `-CoderAutoToggleSidebar <n>` toggles the chat list n times and
    /// prints the transcript probe's numbers for each toggle;
    /// `-CoderPerfReadMiddle` first leaves the end for a row mid-transcript;
    /// `-CoderTogglePanel` toggles the right panel instead, as its button
    /// does, which hides and shows the list with it. `-CoderPanelOnly`
    /// hides the list first, so the panel toggles alone;
    /// `-CoderPanelTab <tab>` opens the panel on that tab.
    private func toggleSidebarForProbe() async {
        let count = UserDefaults.standard.integer(forKey: "CoderAutoToggleSidebar")
        guard count > 0 else { return }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-CoderPanelOnly") { sidebarHidden = true }
        try? await Task.sleep(for: .seconds(3))
        if ProcessInfo.processInfo.arguments.contains("-CoderPerfReadMiddle") {
            TranscriptPerfProbe.shared.readMiddle()
            try? await Task.sleep(for: .seconds(1))
        }
        for index in 1...count {
            let togglesPanel = arguments.contains("-CoderTogglePanel")
            let label = togglesPanel ? (prefersPanelOpen ? "close" : "open") : (showsSidebar ? "hide" : "show")
            TerminalLayoutProbe.reset()
            PanelLayoutProbe.widths = []
            TranscriptPerfProbe.shared.begin()
            if togglesPanel {
                prefersPanelOpen.toggle()
            } else {
                toggleSidebar()
            }
            try? await Task.sleep(for: .milliseconds(1200))
            TranscriptPerfProbe.shared.end("toggle=\(index) \(label)")
            print("Probe panel toggle=\(index) panelWidths=\(PanelLayoutProbe.widths.sorted()) terminalLayouts=\(TerminalLayoutProbe.layouts) terminalWidths=\(TerminalLayoutProbe.widths.sorted()) terminalResizes=\(TerminalLayoutProbe.resizes)")
            try? await Task.sleep(for: .milliseconds(400))
        }
        print("Probe done")
    }

    @ViewBuilder private var pill: some View {
        if isFullPreview {
            PreviewColumnControls(model: panel, badge: unreadBadge) { isPanelExpanded = false }
        } else if [.chats, .panel, .overview].contains(variant) {
            ChatColumnPill(
                workspace: panel.workspacePill.map { status in
                    .init(name: panel.workspaceName ?? "", systemImage: status.systemImage, statusLabel: status.label,
                          isRunning: status.kind == .success) {}
                },
                share: {}
            )
        }
    }

    private var projectColumn: ProjectColumn {
        ProjectColumn(
            state: projectColumnState,
            openItem: project.map { OpenProjectItem(projectID: $0.projectID) },
            chatRow: { chat, spoken, isExpanded, toggle in
                AnyView(ChatRowView(
                    chat: chat, isActive: false, modelName: "Claude Sonnet", now: .now,
                    isExpanded: isExpanded, onToggleExpanded: toggle, spokenDetails: spoken
                ))
            },
            chatMenu: { [chatActions] chat in AnyView(ChatActionsMenuContent(chat: chat, surface: .projectRow, actions: chatActions)) },
            onOpenChat: { _ in }
        )
    }

    @ViewBuilder private var content: some View {
        switch variant {
        case .chats, .panel, .overview:
            TwoPane(
                inspector: prefersPanelOpen, isReplacedByPanel: panelReplacesList || isFullPreview, badge: unreadBadge,
                showsLeading: showsSidebar, hideLeading: { if !sidebarHidden { toggleSidebar() } }
            ) {
                NavigationStack {
                    if selection == .projects {
                        ProjectsListView(model: projects, automationCounts: [ProjectsHarness.platformID: 2]) { _ in }
                    } else {
                        agentsList
                    }
                }
            } detail: {
                NavigationStack {
                    ConversationWithPanel(
                        panel: panel, bridge: bridge, opensSheet: prefersPanelOpen,
                        overview: overview?.conversation, automations: overview?.automations,
                        project: ChatOverviewProject(name: "Platform API") {}, onOpenChat: { _ in }, onViewWorkspace: { _ in }
                    ) { isPanelOpen in
                        ConversationView(
                            model: conversation, composer: composer, attachments: attachments, context: context,
                            workspaceName: workspaceName,
                            workspaceMenu: workspaceName == panel.workspaceName
                                ? conversationWorkspaceMenu(panel: panel, isPanelOpen: isPanelOpen) { _ in } : nil,
                            chatActions: { [chatActions] chat, status in
                                AnyView(ChatActionsMenuContent(chat: chat, surface: .topBar, actions: chatActions, liveStatus: status))
                            },
                            onOpenParent: { _ in },
                            unarchive: .actions(chatActions),
                            isPanelOpen: isPanelOpen,
                            voiceMode: voiceMode
                        )
                    }
                }
            }
        case .project:
            TwoPane(showsLeading: showsSidebar, hideLeading: { if !sidebarHidden { toggleSidebar() } }) {
                NavigationStack {
                    ProjectsListView(model: projects, column: projectColumn) { opened in
                        project = ProjectPageModel(
                            projectID: opened.id, cache: projectsCache, service: projectsService, currentUserID: ProjectsHarness.userID
                        )
                    }
                    .onChange(of: project?.projectID, initial: true) { _, id in
                        projectColumnState.follow(id.map { OpenProjectItem(projectID: $0) })
                    }
                }
            } detail: {
                NavigationStack {
                    if let project {
                        ProjectPageView(
                            model: project,
                            onOpenChat: { _ in },
                            onNewChat: { _ in },
                            chatRow: { chat, spoken in
                                AnyView(ChatRowView(chat: chat, isActive: false, modelName: "Claude Sonnet", now: .now, spokenDetails: spoken))
                            },
                            chatMenu: { [chatActions] chat in AnyView(ChatActionsMenuContent(chat: chat, surface: .projectRow, actions: chatActions)) },
                            onOpenAutomation: offersAutomations ? { _ in } : nil,
                            isOffline: projectSearch == .offline,
                            onDeleted: {}
                        )
                        .id(project.projectID)
                    } else {
                        CoderColor.surfacePrimary.ignoresSafeArea()
                    }
                }
            }
        case .workspaces:
            TwoPane(showsLeading: showsSidebar, hideLeading: { if !sidebarHidden { toggleSidebar() } }) {
                NavigationStack {
                    WorkspacesListView(model: workspaces, actions: workspaceActions, onOpenWorkspace: { _ in }, onAttachToChat: { _ in }, batch: workspaceBatch)
                }
            } detail: {
                NavigationStack {
                    HarnessWorkspaceDetail(name: "coder-dev-jordan", actions: workspaceActions, service: workspacesService, startupLogs: startupLogs, sharing: sharing, ports: ports, builds: builds, notices: notices)
                }
            }
            .environment(\.selectedWorkspaceID, workspaces.workspaces?.first { $0.name == "coder-dev-jordan" }?.id)
            .workspaceActionsPresentations(workspaceActions)
        case .settings:
            TwoPane(showsLeading: showsSidebar, hideLeading: { if !sidebarHidden { toggleSidebar() } }) {
                NavigationStack { settingsView(selection: $settingsRoute) }
            } detail: {
                NavigationStack {
                    settingsView(selection: nil).destination(for: settingsRoute ?? .agents(.general))
                        .id(settingsRoute)
                }
            }
            .onAppear { if settingsRoute == nil { settingsRoute = .agents(.general) } }
        }
    }

    private var showsSidebar: Bool { !sidebarHidden }

    private var unreadBadge: String? {
        let count = agents.chats?.count(where: \.hasUnread) ?? 0
        return count > 0 ? String(count) : nil
    }

    private var isFullPreview: Bool {
        prefersPanelOpen && [.chats, .panel, .overview].contains(variant) && panel.showsFullPreview(isExpanded: isPanelExpanded)
    }

    private var panelReplacesList: Bool {
        prefersPanelOpen && [.chats, .panel, .overview].contains(variant) && PaneMetrics.panelReplacesList(in: windowWidth)
    }

    private func toggleSidebar() {
        withAnimation { sidebarHidden.toggle() }
    }

    private func settingsView(selection: Binding<SettingsView.Route?>?) -> SettingsView {
        SettingsView(
            account: HarnessFixtures.accounts[0],
            accounts: HarnessFixtures.accounts,
            agents: settings,
            notifications: HarnessFixtures.notificationSettings,
            usage: usage,
            isConnected: true,
            unlockMethod: .biometry(.faceID),
            requireBiometry: $requireBiometry,
            onSelectAccount: { _ in }, onAddDeployment: {}, onRemoveAccount: { _ in }, onSignOut: {},
            selection: selection
        )
    }

    private var agentsList: some View {
        AgentsListView(
            model: agents, actions: chatActions,
            // A tap selects the row, as the app's chat detail does on open.
            onNewChat: {}, onOpenChat: { agents.showChat($0.id) }
        )
    }

    /// `-CoderPanelTab <tab>`, `-CoderPanelPage <section>` of Overview, `-CoderPanelFile <path>` of Git,
    /// and `-CoderPanelRemote YES` for the pull request instead of the working changes.
    private func openPanelPage() {
        let defaults = UserDefaults.standard
        if let tab = defaults.string(forKey: "CoderPanelTab").flatMap(PanelTab.init) { panel.tab = tab }
        panel.overviewPage = defaults.string(forKey: "CoderPanelPage").flatMap(OverviewSection.init)
        if let file = defaults.string(forKey: "CoderPanelFile") { panel.git.openFile = file }
    }

    private func setUp() async {
        async let active: Void = markActiveRows()
        panel.git.composer = bridge
        openPanelPage()
        if !UserDefaults.standard.bool(forKey: "CoderPanelRemote") { await PanelHarness.selectWorking(panel) }
        if variant == .panel {
            bridge.addLineComment(DiffLineComment(
                fileName: "provisionerd/runner.go", startLine: 215, endLine: 215,
                content: "deadline := time.Now().Add(r.timeout)",
                text: "Use the injected clock here, not time.Now(), so the test can control it."
            ))
        }
        if let batch, let workspaceBatch { await batch.run(workspaceBatch) }
        await active
    }

    /// `-CoderActiveChat <title>` selects another row, for the selection's
    /// edges in the middle or at the end of a section.
    private var activeChatTitle: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CoderActiveChat"), index + 1 < arguments.count else {
            return "Fix flaky provisioner test"
        }
        return arguments[index + 1]
    }

    private func markActiveRows() async {
        guard variant != .workspaces else { return }
        for _ in 0..<100 {
            if let chat = agents.chats?.first(where: { $0.title == activeChatTitle }) {
                agents.showChat(chat.id)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
#endif
