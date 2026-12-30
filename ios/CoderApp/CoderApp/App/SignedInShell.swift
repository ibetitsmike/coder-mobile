import AgentsFeature
import AutomationsFeature
import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import ConversationFeature
import DesignKit
import PanelFeature
import ProjectsFeature
import QueryCache
import SettingsFeature
import SwiftUI
import UsageKit
import WorkspacesFeature

/// The three tabs (docs/10). Agents and Workspaces fill in with their
/// milestones; when the user may not use Agents the app opens on Workspaces
/// (docs/10 screen 06).
struct SignedInShell: View {
    enum TabID: String, Hashable {
        case agents
        case workspaces
        case settings
        /// The detached New chat button beside the tab bar (docs/10 screen 07).
        /// The button is New workspace on the Workspaces tab.
        case newChat
    }

    /// The detached action beside the tab bar (docs/10 screen 07). iOS 26
    /// only offers the detached slot for the search role.
    /// The button is New workspace on the Workspaces tab.
    static var newChatRole: TabRole {
        if #available(iOS 27.0, *) { .prominent } else { .search }
    }

    @Bindable var app: AppModel
    let session: SignedInSession
    @State private var selection: TabID = .agents
    @State private var showingSwitcher = false
    @State private var agentsPath: [AgentsRoute] = []
    @State private var showsNewChat = false
    @State private var showsNewWorkspace = false
    @State private var workspacesPath: [WorkspaceRoute] = []
    @State private var showsTemplateUnavailable = false
    /// The workspace "Attach to a new chat" hands to screen 09.
    @State private var newChatWorkspace: Workspace?
    /// The project "New Chat in Project" hands to screen 09.
    @State private var newChatProject: ChatProject?
    @State private var newProjectForm: ProjectFormModel?
    /// The new chat page dictates its prompt and the chat opens in voice
    /// mode (the Talk to Coder intent and control).
    @State private var newChatVoiceMode = false
    /// The failed build "Debug with Coder Agents" hands to screen 09.
    @State private var newChatDebugBuildID: String?
    @State private var newChatLinkPrompt: String?
    /// Bumped by each link so a link that arrives while the page shows
    /// builds a new one (the web remounts the form by key).
    @State private var newChatGeneration = 0
    /// Bumped to replace the regular layout's inline new chat page.
    @State private var startPageGeneration = 0
    /// A debug link waiting for the experiments.
    @State private var pendingLink: NewChatLink?
    /// Open conversations, kept above the layout (docs/11).
    @State private var chatScreens: ChatScreenStore
    @State private var automationForms: AutomationForms
    /// The compact Settings stack and the regular layout's section.
    @State private var settingsNavigation = SettingsNavigation()
    /// The user hid the regular layout's list with the toggle.
    @SceneStorage("shell.sidebarCollapsed") private var listCollapsed = false
    @SceneStorage private var savedChatID: String?
    @SceneStorage private var automationDraft: String?
    @State private var automationDraftRestored = false
    @State private var restored = false
    @State private var restoringChatID: String?
    @State private var showsJump = false
    @State private var keys = PaneKeys()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.windowTarget) private var windowTarget
    @Environment(\.windowWidth) private var windowWidth
    /// The regular top bar's inbox popover.
    @State private var showsInbox = false
    @SceneStorage(PanelPreference.openKey) private var prefersPanelOpen = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.shellLayout) private var layout

    init(app: AppModel, session: SignedInSession) {
        self.app = app
        self.session = session
        _savedChatID = SceneStorage("shell.chat.\(session.account.deployment.rawValue).\(session.account.userID)")
        _automationDraft = SceneStorage(
            "shell.automation.\(session.account.deployment.rawValue).\(session.account.userID)"
        )
        _chatScreens = State(initialValue: ChatScreenStore(session: session))
        _automationForms = State(initialValue: AutomationForms(
            feed: session.automations, acts: session.automationActs, userID: session.account.userID
        ))
        #if DEBUG
        // `-CoderInitialTab workspaces`, `-CoderOpenSwitcher YES`,
        // `-CoderOpenNewProject YES` and `-CoderOpenInbox YES` reach screens
        // that HID taps cannot, such as the closed Duo's.
        if let tab = UserDefaults.standard.string(forKey: "CoderInitialTab").flatMap(TabID.init) {
            _selection = State(initialValue: tab)
        }
        _showingSwitcher = State(initialValue: UserDefaults.standard.bool(forKey: "CoderOpenSwitcher"))
        _showsInbox = State(initialValue: UserDefaults.standard.bool(forKey: "CoderOpenInbox"))
        if UserDefaults.standard.bool(forKey: "CoderOpenNewProject") {
            _newProjectForm = State(initialValue: session.projectsList.makeCreateForm())
        }
        #endif
    }

    /// An open workspace on the Workspaces stack.
    struct WorkspaceRoute: Hashable {
        let owner: String
        let name: String
    }

    /// A screen on the Agents stack.
    enum AgentsRoute: Hashable {
        case chat(String)
        case automation(AutomationRef)
        case projects
        case project(String)

        var chatID: String? { if case .chat(let id) = self { id } else { nil } }

        /// The path after a sub-agent's parent link: back to the parent when
        /// it opened this chat, else the parent on top, as from search or a
        /// link (DECISIONS P22).
        static func openingParent(_ parentID: String, in path: [AgentsRoute]) -> [AgentsRoute] {
            if path.count >= 2, path[path.count - 2] == .chat(parentID) { return Array(path.dropLast()) }
            return path + [.chat(parentID)]
        }
    }

    var body: some View {
        Group {
            switch layout {
            case .compact: compactTabs
            case .regular: regularShell
            }
        }
        .focusedSceneValue(\.shellCommands, ShellActions(perform: perform))
        // iPadOS routes view shortcuts even when a UIKit editor has focus
        // and the scene menu has no focused SwiftUI value.
        .background {
            ZStack { ShellCommandButtons(shell: ShellActions(perform: perform)) }
                .opacity(0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .onChange(of: windowWidth > 0, initial: true) { _, measured in
            if measured { restoreWindow() }
        }
        .onChange(of: agentsPath.last?.chatID) { _, id in
            if restored { savedChatID = id }
            if id != restoringChatID { restoringChatID = nil }
        }
        .sheet(isPresented: $showsJump) {
            JumpSearchView(session: session, openChat: { id in
                showsJump = false
                follow(.chat(id: id, voiceMode: false))
            }, openWorkspace: { workspace in
                showsJump = false
                selection = .workspaces
                openWorkspace(workspace)
            }, newChat: {
                showsJump = false
                newChat()
            })
        }
        .automationFormSheet(forms: automationForms, isOffline: session.agentsList.isOffline)
        .workspaceTemplateUnavailableAlert(isPresented: $showsTemplateUnavailable)
        .onChange(of: listedWorkspace(workspacesPath.first)?.isTemplateAvailable == false) { _, isUnavailable in
            guard isUnavailable else { return }
            workspacesPath = []
            showsTemplateUnavailable = true
        }
        .fullScreenCover(isPresented: $showsNewChat, onDismiss: {
            // One that came in while the page was sending.
            if shares?.hasShares == true { showsNewChat = true }
        }) {
            NewChatScreen(
                sharesFrom: shares,
                session: session,
                workspace: newChatWorkspace,
                project: newChatProject,
                startsDictation: newChatVoiceMode,
                debugBuildID: newChatDebugBuildID,
                linkPrompt: newChatLinkPrompt,
                onClose: {
                    shares?.discardShares()
                    showsNewChat = false
                }
            ) { chat, firstMessage in
                showsNewChat = false
                selection = .agents
                if let firstMessage { chatScreens.showFirstMessage(firstMessage) }
                if newChatVoiceMode { chatScreens.presentVoiceMode(chat.id) }
                // The chat is in place under the cover as it slides down; an
                // animated push would show the list beside it.
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    if case .project(let projectID) = agentsPath.last, projectID == chat.projectID {
                        agentsPath.append(.chat(chat.id))
                    } else {
                        agentsPath = [.chat(chat.id)]
                    }
                }
            }
            .environment(\.openAPIKeysSettings, openAPIKeysSettings)
            .id(newChatGeneration)
        }
        .sheet(isPresented: $showsNewWorkspace) { CreateWorkspaceView(templates: session.workspaceTemplates, onCreated: openWorkspace) }
        .sheet(isPresented: $showingSwitcher) {
            NavigationStack {
                AccountSwitcherView(
                    current: session.account.deployment,
                    accounts: app.accounts,
                    onSelect: { showingSwitcher = false; app.select($0) },
                    onAdd: { showingSwitcher = false; app.addDeployment() },
                    onRemove: { account in Task { await app.remove(account) } },
                    onClose: { showingSwitcher = false }
                )
            }
        }
        .sheet(item: $newProjectForm) { form in
            ProjectFormSheet(model: form) { project in
                newProjectForm = nil
                session.agentsList.selectScope(project.id, label: project.name)
            }
        }
        .agentsListPresentations(session.agentsList) { chat in
            selection = .agents
            agentsPath = [.chat(chat.id)]
        }
        .onChange(of: session.canUseAgents) { _, canUseAgents in
            if canUseAgents == false, selection == .agents { selection = .workspaces }
        }
        .chatActionsPresentations(session.chatActions)
        .onChange(of: showsNewChat) { _, shows in
            if !shows {
                newChatWorkspace = nil
                newChatProject = nil
                newChatVoiceMode = false
                newChatDebugBuildID = nil
                newChatLinkPrompt = nil
            }
        }
        .onChange(of: automationForms.draftText) { _, text in
            if automationDraftRestored {
                automationDraft = text.map {
                    AutomationDraftStore.seal($0, for: session.account, defaults: app.defaults)
                }
            }
        }
        .onChange(of: session.experiments, initial: true) { _, experiments in
            guard experiments.contains(.chatAutomations), !session.isDemo, !automationDraftRestored else {
                return
            }
            automationDraftRestored = true
            let text = automationDraft.flatMap {
                AutomationDraftStore.open($0, for: session.account, defaults: app.defaults)
            }
            if let text { automationForms.restore(text) } else { automationDraft = nil }
        }
        .onChange(of: session.areExperimentsSettled) { openPendingLink() }
        .onChange(of: app.isLocked ? nil : session.externalRoute, initial: true) { _, route in
            guard let route else { return }
            session.externalRoute = nil
            follow(route)
        }
        .onChange(of: !app.isLocked && shares?.opensShare == true, initial: true) { _, opens in
            guard opens, app.opensShare else { return }
            app.opensShare = false
            newChat()
        }
        .onChange(of: agentsPath, initial: true) { _, path in
            chatScreens.retain(only: Set(path.compactMap(\.chatID)))
        }
        .onChange(of: visibleChatID, initial: true) { _, chatID in
            session.agentsList.showChat(chatID)
            if layout == .regular, chatID != nil, keys.pane == .content {
                Task { @MainActor in
                    await Task.yield()
                    keys.focus(.content)
                }
            }
        }
        // A dialog's "Go to workspace parameters": the workspace's detail
        // takes the request and opens the form.
        .onChange(of: session.workspaceActions.parametersRequest) { _, request in
            guard let request else { return }
            selection = .workspaces
            let route = WorkspaceRoute(owner: request.ownerName, name: request.workspaceName)
            if workspacesPath.first != route { workspacesPath = [route] }
        }
        // Leaving the tab leaves Select mode (a run keeps going).
        .onChange(of: selection) { _, tab in
            if tab != .workspaces { session.workspaceBatch.end() }
        }
        .onChange(of: layout) { _, layout in
            foldPanel(into: layout)
        }
        .onChange(of: scenePhase) { old, new in
            // A restart or update suspended between its stop and its start
            // continues on return (docs/10 screen 21).
            if old == .background, new != .background {
                session.agentsList.setInFront(true)
                session.chatStores.setInFront(true)
                session.workspaceActions.resumePendingSequences()
                Task { await session.proxies.refetchRegions() }
                LocalNotifications.shared.scheduleRefresh()
                AgentActivities.shared.clearEnded()
                Task { await session.refreshNotifications() }
                Task { await session.syncActivities() }
                Task { await session.inbox.refresh() }
                session.defaultSchedule.refresh()
            }
            if new == .background {
                session.agentsList.setInFront(false)
                session.chatStores.setInFront(false)
                recordForBackground()
                let end = SignedInSession.beginBackgroundTask("Workspace schedule")
                Task {
                    await session.defaultSchedule.finishSaving()
                    end()
                }
                AgentActivities.shared.watchFromBackground(in: app)
                QuickActions.shared.refresh(app)
                ShareSuggestions.publish(app)
            }
        }
        .overlay(alignment: .top) {
            // Below the bars, so the back button stays free.
            CoderToastOverlay(toast: Binding(get: { session.defaultSchedule.toast }, set: { session.defaultSchedule.toast = $0 }))
                .padding(.top, layout == .regular ? 108 : 54)
        }
        .onAppear {
            app.bootstrapIfNeeded()
            session.defaultSchedule.refresh()
            LocalNotifications.shared.scheduleRefresh()
            session.syncInboxWatch()
            Task { await session.refreshNotifications() }
            Task { await session.syncActivities() }
            Task { await session.inbox.refresh() }
        }
        .onChange(of: session.chatActions.archivedAndDeletedChatID) { _, archivedID in
            if let archivedID { leaveArchivedChat(archivedID, cache: session.cache) }
        }
        .environment(\.isStatusStale, session.agentsList.isStale)
        .environment(\.isOffline, session.agentsList.isOffline)
        .environment(\.newWorkspaceFlow, NewWorkspaceFlow(
            isAvailable: { [templates = session.workspaceTemplates] organizationID in templates.canCreate(in: organizationID) },
            prepare: { [templates = session.workspaceTemplates] in await templates.refresh() },
            content: { [templates = session.workspaceTemplates] organizationID, onCreated in
                AnyView(CreateWorkspaceView(templates: templates, organizationID: organizationID, onCreated: onCreated))
            }
        ))
        .environment(\.accountButton, AccountButtonContext(
            name: accountName, host: session.account.deployment.displayHost, picture: session.account.picture,
            open: { showingSwitcher = true }
        ))
        .environment(\.mcpConnectionsPage, MCPConnectionsPage { [settings = session.agentSettings] organizationID, isPushed in
            AnyView(MCPConnectionsSheet(settings: settings, organizationID: organizationID, isPushed: isPushed))
        })
        .environment(\.compactionSettingsPage, CompactionSettingsPage { [settings = session.agentSettings] in
            AnyView(CompactionSettingsScreen(settings: settings))
        })
    }

    /// Leaves the demo; nil for a signed-in account.
    private var exitDemo: (() -> Void)? {
        session.isDemo ? { app.exitDemo() } : nil
    }

    // MARK: Compact

    // Until the app knows that the user can create one, the button stays New chat.
    private var createsWorkspace: Bool { selection == .workspaces && session.workspaceTemplates.canCreate }

    private var compactTabs: some View {
        TabView(selection: $selection) {
            Tab("Agents", image: "coder.agents", value: TabID.agents) {
                NavigationStack(path: $agentsPath) {
                    agentsList
                        .navigationDestination(for: AgentsRoute.self, destination: agentsDestination)
                }
            }
            Tab("Workspaces", systemImage: "display", value: TabID.workspaces) {
                NavigationStack(path: $workspacesPath) {
                    workspacesList
                        .navigationDestination(for: WorkspaceRoute.self) { route in
                            // A link replacing the open workspace keeps the
                            // destination's place in the stack, and with it the
                            // old screen's state, unless the identity changes.
                            workspaceScreen(route).id(route)
                        }
                }
                .workspaceActionsPresentations(session.workspaceActions)
            }
            Tab("Settings", systemImage: "slider.horizontal.3", value: TabID.settings) {
                NavigationStack(path: $settingsNavigation.compactPath) {
                    settingsView(selection: nil)
                }
            }
            // The inbox's row is in Settings, so its count shows on the tab.
            .badge(session.inbox.badgeLabel.map { Text(verbatim: $0) })
            Tab(value: TabID.newChat, role: SignedInShell.newChatRole) { Color.clear }
                label: { ShellActionLabel(createsWorkspace: createsWorkspace) }
        }
        .onChange(of: selection) { old, new in
            if new == .newChat {
                selection = old
                if old == .workspaces && session.workspaceTemplates.canCreate {
                    showsNewWorkspace = true
                } else {
                    if old == .agents { newChatProject = session.agentsList.scopedProject }
                    showsNewChat = true
                }
            }
        }
    }

    // MARK: Regular

    private var regularShell: some View {
        RegularShellFrame(selection: $selection, onReselect: reselectTab) {
            SidebarControls(
                collapsed: listCollapsed,
                badge: sidebarBadge,
                toggle: toggleSidebar,
                showsNewChat: selection == .agents && !isProjectsContext && session.canUseAgents != false,
                newChat: newChat
            )
        } trailing: {
            regularTrailingControls
        } content: {
            Group {
                switch selection {
                case .agents, .newChat: regularAgents
                case .workspaces: regularWorkspaces
                case .settings: regularSettings
                }
            }
            .modifier(PaneKeyboard(keys: keys, hasChat: visibleChatID != nil,
                                   canCompose: selection == .agents && !isProjectsContext,
                                   hasSidebar: !listCollapsed, hasInspector: prefersPanelOpen && visibleChatID != nil,
                                   closeInspector: { prefersPanelOpen = false }))
            .environment(\.selectedChatID, visibleChatID)
            .environment(\.selectedWorkspaceID, workspaceID(workspacesPath.first))
            .environment(\.openChatWindow, supportsMultipleWindows ? OpenPaneWindow { openInWindow(.chat($0)) } : nil)
            .environment(\.openWorkspaceWindow, supportsMultipleWindows ? OpenPaneWindow { openInWindow(.workspace($0)) } : nil)
        }
    }

    // Keep the rings on every tab so the tabs beside them do not move with each switch.
    private var showsUsageRings: Bool {
        !session.agentsList.isOffline
            && session.agentsList.isWatchConnected != false && !session.usageIndicator.sections.isEmpty
    }

    @ViewBuilder
    private var regularTrailingControls: some View {
        JumpButton { showsJump = true }
        InboxBellButton(count: session.inbox.unreadCount) { showsInbox = true }
            .popover(isPresented: $showsInbox, arrowEdge: .top) {
                NavigationStack { inboxView }
                    .frame(idealWidth: 420, idealHeight: 620)
                    .presentationCompactAdaptation(.sheet)
            }
        if showsUsageRings { UsageIndicatorButton(model: session.usageIndicator) }
        AccountMenu(usage: session.usageIndicator, showsRings: showsUsageRings)
            .task(id: session.account.username) { await session.usageIndicator.observe(username: session.account.username) }
    }

    private var inboxView: InboxView {
        InboxView(
            model: session.inbox,
            deployment: session.account.deployment.baseURL,
            onOpen: openInboxLink,
            onOpenSettings: openNotificationSettings
        )
    }

    /// An inbox link to one of the app's own screens.
    private func openInboxLink(_ link: InboxLink) {
        showsInbox = false
        switch link {
        case .workspace(let owner, let name):
            selection = .workspaces
            workspacesPath = [WorkspaceRoute(owner: owner, name: name)]
        case .chat(let id):
            guard session.canUseAgents != false else { return }
            selection = .agents
            agentsPath = [.chat(id)]
        case .agents:
            guard session.canUseAgents != false else { return }
            selection = .agents
            agentsPath = []
        case .workspaces(let filter):
            selection = .workspaces
            workspacesPath = []
            if let filter { session.workspacesList.setQuery(filter) }
        case .browser(let url):
            openURL(url)
        }
    }

    /// The inbox's settings button: Notifications, which the demo has not.
    private var openNotificationSettings: (() -> Void)? {
        guard !session.isDemo else { return nil }
        return {
            showsInbox = false
            selection = .settings
            switch layout {
            case .compact: settingsNavigation.compactPath.append(.notifications)
            case .regular: settingsNavigation.regularRoute = .notifications
            }
        }
    }

    private var regularAgents: some View {
        TwoPane(inspector: prefersPanelOpen && visibleChatID != nil, showsLeading: !listCollapsed) {
            NavigationStack(path: agentsLeadingPath) {
                agentsList
                    .navigationDestination(for: AgentsRoute.self) { _ in
                        ProjectsListView(
                            model: session.projectsList,
                            selectedProjectID: selectedProjectID,
                            onDeleted: { id in if selectedProjectID == id { agentsPath = [.projects] } }
                        ) { project in
                            agentsPath = [.projects, .project(project.id)]
                        }
                        .toolbar {
                            Button("New project", systemImage: "plus", action: session.projectsList.presentCreateForm)
                                .labelStyle(.titleAndIcon)
                                .disabled(!session.projectsList.canCreate)
                        }
                        .onChange(of: session.projectsList.tab) { _, tab in
                            // No row stays selected for a project the new tab does not list.
                            if let id = selectedProjectID, let projectTab = session.projectsList.tab(of: id), projectTab != tab {
                                agentsPath = [.projects]
                            }
                        }
                    }
            }
        } detail: {
            NavigationStack(path: agentsDetailPath) {
                agentsDetailRoot
                    .navigationDestination(for: AgentsRoute.self, destination: agentsDestination)
            }
        }
    }

    private var regularWorkspaces: some View {
        TwoPane(showsLeading: !listCollapsed) {
            NavigationStack { workspacesList }
        } detail: {
            NavigationStack {
                if let route = workspacesPath.first {
                    workspaceScreen(route).id(route)
                } else {
                    WorkspaceStartPage(model: session.workspacesList, openWorkspace: openWorkspace) {
                        perform(.find)
                    }
                }
            }
        }
        .workspaceActionsPresentations(session.workspaceActions)
    }

    private var regularSettings: some View {
        TwoPane(showsLeading: !listCollapsed) {
            NavigationStack { settingsView(selection: $settingsNavigation.regularRoute) }
        } detail: {
            NavigationStack {
                settingsView(selection: nil).destination(for: settingsNavigation.regularRoute ?? defaultSettingsRoute)
                    .id(settingsNavigation.regularRoute)
            }
        }
        .onAppear {
            if settingsNavigation.regularRoute == nil { settingsNavigation.regularRoute = defaultSettingsRoute }
        }
    }

    /// "settings" in the API keys help leaves the chat or the new chat page
    /// for Settings, as the web's link does.
    private var openAPIKeysSettings: OpenAPIKeysSettingsAction {
        OpenAPIKeysSettingsAction {
            showsNewChat = false
            settingsNavigation.openAPIKeys(sections: session.agentSettings.sections, defaultRoute: defaultSettingsRoute)
            selection = .settings
        }
    }

    private var defaultSettingsRoute: SettingsView.Route {
        session.agentSettings.sections.first.map(SettingsView.Route.agents) ?? .deployments
    }

    // MARK: Agents panes

    private var agentsList: some View {
        AgentsListView(
            model: session.agentsList,
            actions: session.chatActions,
            onNewChat: newChat,
            onOpenChat: { chat in agentsPath = [.chat(chat.id)] },
            onOpenProject: { project in agentsPath = [.project(project.id)] },
            onNewProject: { newProjectForm = session.projectsList.makeCreateForm() },
            onManageProjects: { agentsPath = [.projects] },
            usage: session.isDemo ? nil : session.usageIndicator,
            username: session.account.username
        )
    }

    @ViewBuilder
    private func agentsDestination(_ route: AgentsRoute) -> some View {
        switch route {
        case .chat(let chatID):
            chatScreen(chatID)
        case .automation(let ref):
            automationPage(ref: ref, known: session.automations.rows.first { $0.ref == ref })
        case .projects:
            ProjectsListView(model: session.projectsList) { project in
                agentsPath.append(.project(project.id))
            }
        case .project(let projectID):
            ProjectScreen(
                session: session,
                projectID: projectID,
                onOpenChat: { chat in agentsPath.append(.chat(chat.id)) },
                onNewChat: { project in
                    newChatProject = project
                    showsNewChat = true
                },
                onDeleted: {
                    agentsPath = []
                    session.chatActions.toast = ProjectPageModel.deletedToast
                }
            )
        }
    }

    /// The title of an open chat the share sheet may offer.
    private func suggestedTitle(_ models: ChatScreenModels) -> String? {
        guard !session.isDemo, !app.requireBiometry, let chat = models.conversation.chat, chat.ownerID == session.account.userID,
              chat.parentChatID == nil, !chat.archived, !chat.title.isEmpty else { return nil }
        return chat.title
    }

    private func chatScreen(_ chatID: String) -> some View {
        let models = chatScreens.models(for: chatID, isOnPath: agentsPath.contains(.chat(chatID)))
        return ChatScreen(
            session: session,
            models: models,
            attachments: session.attachments,
            actions: session.chatActions,
            onOpenChat: { agentsPath.append(.chat($0)) },
            onOpenAutomation: { agentsPath.append(.automation($0)) },
            onOpenParent: { agentsPath = AgentsRoute.openingParent($0, in: agentsPath) }
        ) { workspace in
            selection = .workspaces
            openWorkspace(workspace)
        }
        .onChange(of: shares?.hasShare(forChat: chatID) == true && models.composer.canTakeShare, initial: true) { _, takes in
            if takes { app.takeShares(into: models.composer) }
        }
        .onChange(of: suggestedTitle(models), initial: true) { _, title in
            if let title { ShareSuggestions.donate(chatID: chatID, title: title, accountID: session.notificationID) }
        }
        .onChange(of: restoringChatID == chatID ? models.conversation.pageState : nil, initial: true) { _, state in
            guard let state, state != .loading, agentsPath == [.chat(chatID)] else { return }
            restoringChatID = nil
            if state == .notFound { agentsPath = [] }
        }
        .environment(\.openToolLink, OpenToolLinkAction { link in
            switch link {
            case .chat(let id):
                agentsPath.append(.chat(id))
            case .workspace(let owner, let name):
                selection = .workspaces
                workspacesPath = [WorkspaceRoute(owner: owner, name: name)]
            case .template(let name):
                // The app has no template screen, so the web page opens.
                openURL(session.account.deployment.baseURL.appending(path: "templates").appending(path: name))
            }
        })
        .environment(\.openWorkspaces, OpenWorkspacesAction {
            selection = .workspaces
            workspacesPath = []
        })
        .environment(\.openAPIKeysSettings, openAPIKeysSettings)
        .id(chatID)
    }

    /// How many of the path's leading routes the regular layout shows as
    /// the detail pane's root: a chat, an automation, or a project (after "See all").
    private var agentsDetailRootCount: Int {
        switch agentsPath.first {
        case .chat, .project, .automation: 1
        case .projects: agentsPath.count > 1 ? 2 : 1
        case nil: 0
        }
    }

    private var agentsDetailPath: Binding<[AgentsRoute]> {
        let count = agentsDetailRootCount
        return Binding {
            Array(agentsPath.dropFirst(count))
        } set: { rest in
            agentsPath = Array(agentsPath.prefix(count)) + rest
        }
    }

    @ViewBuilder
    private var agentsDetailRoot: some View {
        let count = agentsDetailRootCount
        if count > 0, let root = agentsPath.prefix(count).last, root != .projects {
            agentsDestination(root).id(root)
        } else {
            ChatStartPage(session: session, sharesFrom: showsNewChat ? nil : shares, openChat: { id in
                              // One that came in while the page was sending gets a
                              // new page; the sent one takes nothing more.
                              if shares?.hasShares == true {
                                  startPageGeneration += 1
                              } else {
                                  agentsPath = [.chat(id)]
                              }
                          },
                          openSearch: { showsJump = true }, showFirstMessage: chatScreens.showFirstMessage)
                .environment(\.openAPIKeysSettings, openAPIKeysSettings)
                .id(session.agentsList.scopedProject?.id)
                .id(startPageGeneration)
        }
    }

    /// The conversation on screen: the top of the Agents path while the
    /// Agents tab is selected. A chat left open under another tab keeps its
    /// draft and scroll position but gets unread dots and notifications.
    private var visibleChatID: String? {
        selection == .agents ? agentsPath.last?.chatID : nil
    }

    private var selectedProjectID: String? {
        agentsPath.lazy.compactMap { route -> String? in
            if case .project(let id) = route { id } else { nil }
        }.first
    }

    private var isProjectsContext: Bool {
        switch agentsPath.first {
        case .projects, .project: true
        default: false
        }
    }

    /// The leading pane pushes the projects list over the chat list while a
    /// project is open; popping it returns to the chats.
    private var agentsLeadingPath: Binding<[AgentsRoute]> {
        Binding {
            isProjectsContext ? [.projects] : []
        } set: { path in
            if path.isEmpty { agentsPath = [] }
        }
    }

    /// Tapping the selected tab returns to its root, as a tab bar does:
    /// for Agents, from the projects back to the chat list.
    private func reselectTab(_ tab: TabID) {
        guard tab == .agents, isProjectsContext else { return }
        withAnimation { agentsPath = [] }
    }

    private func toggleSidebar() {
        withAnimation { listCollapsed.toggle() }
    }

    private var sidebarBadge: String? {
        guard listCollapsed, selection == .agents else { return nil }
        let count = session.agentsList.chats?.count(where: \.hasUnread) ?? 0
        return count > 0 ? String(count) : nil
    }

    private var accountName: String {
        session.account.name.isEmpty ? session.account.username : session.account.name
    }

    // MARK: Fold and unfold

    /// docs/11: an open sidebar becomes the sheet at the large detent when
    /// the device folds, and the sheet turns back into the sidebar.
    private func foldPanel(into layout: ShellLayout) {
        guard let chatID = agentsPath.last?.chatID, let models = chatScreens.existing(chatID) else { return }
        models.showsPanelSheet = layout == .compact && prefersPanelOpen && selection == .agents
    }

    // MARK: Workspaces and settings

    private func openWorkspace(_ workspace: Workspace) {
        guard workspace.isTemplateAvailable else {
            showsTemplateUnavailable = true
            return
        }
        workspacesPath = [WorkspaceRoute(owner: workspace.ownerName, name: workspace.name)]
    }

    private var workspacesList: some View {
        WorkspacesListView(
            model: session.workspacesList,
            actions: session.workspaceActions,
            onOpenWorkspace: openWorkspace,
            onAttachToChat: attachToChat,
            onOpenChat: { chatID in
                selection = .agents
                agentsPath = [.chat(chatID)]
            },
            batch: session.workspaceBatch,
            templates: session.workspaceTemplates
        )
        .onAppear { session.agentsList.startWatching() }
    }

    private func workspaceScreen(_ route: WorkspaceRoute) -> some View {
        WorkspaceScreen(session: session, route: route, onAttachToChat: attachToChat, onDebugBuild: debugBuild) { chat in
            selection = .agents
            agentsPath = [.chat(chat.id)]
        } onDeleted: {
            if workspacesPath.first == route { workspacesPath = [] }
        }
    }

    private func workspaceID(_ route: WorkspaceRoute?) -> String? { listedWorkspace(route)?.id }

    private func listedWorkspace(_ route: WorkspaceRoute?) -> Workspace? {
        guard let route else { return nil }
        return session.workspacesList.workspaces?.first { $0.ownerName == route.owner && $0.name == route.name }
    }

    private func settingsView(selection: Binding<SettingsView.Route?>?) -> SettingsView {
        SettingsView(
            account: session.account,
            accounts: app.accounts,
            agents: session.agentSettings,
            // Nothing notifies about the demo, so its toggles would do nothing.
            notifications: session.isDemo ? nil : session.notificationSettings,
            usage: session.usageIndicator,
            proxies: session.proxies,
            inbox: session.inbox,
            workspaceSchedule: session.defaultSchedule.isOffered ?? (session.defaultSchedule.loadError != nil)
                ? { AnyView(DefaultScheduleView(model: session.defaultSchedule)) }
                : nil,
            automations: automationsPage,
            onOpenInboxLink: openInboxLink,
            onOpenNotificationSettings: openNotificationSettings,
            isConnected: session.agentsList.isWatchConnected,
            // The app lock is the device's, and would outlast the demo.
            unlockMethod: session.isDemo ? nil : BiometryStatus.current.toggleMethod(isOn: app.requireBiometry),
            requireBiometry: $app.requireBiometry,
            keepsChats: session.isDemo ? nil : Binding(get: { session.keepsChats }, set: { app.setKeepsChats($0) }),
            cannotSaveChats: session.cannotSaveChats,
            onSelectAccount: { app.select($0) },
            onAddDeployment: { app.addDeployment() },
            onRemoveAccount: { account in Task { await app.remove(account) } },
            onSignOut: { await app.signOut() },
            onExitDemo: exitDemo,
            selection: selection
        )
    }

    private func openAutomationChat(_ chatID: String) {
        selection = .agents
        agentsPath = [.chat(chatID)]
    }

    private func automationPage(ref: AutomationRef, known: Automation?) -> AnyView {
        AnyView(AutomationPageView(
            feed: session.automations,
            acts: session.automationActs,
            forms: automationForms,
            ref: ref,
            known: known,
            userID: session.account.userID,
            isOffline: session.agentsList.isOffline,
            onOpenChat: openAutomationChat
        ))
    }

    private var automationsPage: (() -> AnyView)? {
        guard session.experiments.contains(.chatAutomations), !session.isDemo else { return nil }
        return {
            AnyView(AutomationsListView(
                feed: session.automations,
                acts: session.automationActs,
                forms: automationForms,
                userID: session.account.userID,
                isOffline: session.agentsList.isOffline,
                onOpenChat: openAutomationChat
            ) { ref, known in
                automationPage(ref: ref, known: known)
            })
        }
    }

    /// What other apps share; nothing outside its screens reaches the demo.
    private var shares: AppModel? { session.isDemo ? nil : app }

    // MARK: Shortcuts

    /// A destination asked for by Siri, a shortcut, a control or a
    /// notification. Only workspaces open without access to Agents.
    private func follow(_ route: ExternalRoute) {
        let needsAgents = switch route {
        case .workspace, .workspaces: false
        default: true
        }
        guard !needsAgents || session.canUseAgents != false else { return }
        switch route {
        case .chat(let id, let voiceMode):
            showsNewChat = false
            selection = .agents
            if voiceMode { chatScreens.presentVoiceMode(id) }
            agentsPath = [.chat(id)]
        case .newChat(let voiceMode):
            newChatVoiceMode = voiceMode
            showsNewChat = true
        case .agents:
            showsNewChat = false
            selection = .agents
        case .workspaces:
            showsNewChat = false
            selection = .workspaces
        case .newChatLink(let link):
            pendingLink = link
            openPendingLink()
        case .workspace(let id):
            Task {
                guard let workspace = try? await session.client.send(API.getWorkspace(workspaceID: id)) else { return }
                selection = .workspaces
                openWorkspace(workspace)
            }
        }
    }

    /// What the user read in the app becomes the starting point of the next
    /// background refresh, which iOS then schedules.
    private func recordForBackground() {
        let end = SignedInSession.beginBackgroundTask("Notifications")
        Task {
            await session.refreshNotifications()
            LocalNotifications.shared.scheduleRefresh()
            end()
        }
    }

    /// docs/07 section 10: Mod+N, a new agent.
    private func newChat() {
        guard session.canUseAgents != false else { return }
        if layout == .regular {
            selection = .agents
            agentsPath = []
            Task { @MainActor in
                await Task.yield()
                keys.focus(.content)
            }
            return
        }
        // A scoped Agents list creates in its project (SPEC 8.3).
        if selection == .agents, !isProjectsContext { newChatProject = session.agentsList.scopedProject }
        showsNewChat = true
    }

    private func openInWindow(_ destination: WindowTarget.Destination) {
        openWindow(value: WindowTarget(deployment: session.account.deployment.rawValue,
                                       userID: session.account.userID, destination: destination))
    }

    private func restoreWindow() {
        guard !restored else { return }
        restored = true
        guard agentsPath.isEmpty, workspacesPath.isEmpty, session.externalRoute == nil else { return }
        if let target = windowTarget, target.deployment == session.account.deployment.rawValue,
           target.userID == session.account.userID {
            switch target.destination {
            case .chat(let id):
                restoringChatID = savedChatID
                follow(.chat(id: savedChatID ?? id, voiceMode: false))
            case .workspace(let id): follow(.workspace(id: id))
            }
        } else if layout == .regular, selection == .agents, let savedChatID {
            restoringChatID = savedChatID
            follow(.chat(id: savedChatID, voiceMode: false))
        }
    }

    private func perform(_ action: ShellActions.Action) {
        switch action {
        case .newChat: newChat()
        case .jump:
            if layout == .regular { showsJump.toggle() } else { toggleSearch() }
        case .settings: selection = .settings
        case .agents: if session.canUseAgents != false { selection = .agents }
        case .workspaces: selection = .workspaces
        case .sidebar: if layout == .regular { toggleSidebar() }
        case .inspector: keys.inspector += 1
        case .find:
            guard layout == .regular else { toggleSearch(); return }
            if selection == .settings || isProjectsContext && selection == .agents {
                selection = session.canUseAgents == false ? .workspaces : .agents
                agentsPath = []
            }
            listCollapsed = false
            Task { @MainActor in
                await Task.yield()
                keys.find += 1
            }
        case .previousChat, .nextChat:
            guard selection == .agents, !isProjectsContext else { return }
            keys.cycle += action == .nextChat ? 1 : -1
        case .top, .latest:
            guard visibleChatID != nil, !(keys.responder is UITextInput) else { return }
            keys.scroll = TranscriptScrollRequest(action == .top ? .top : .latest)
        }
    }

    /// docs/07 section 10: Mod+K toggles chat search.
    private func toggleSearch() {
        guard session.canUseAgents != false else { return }
        selection = .agents
        session.agentsList.isSearchPresented.toggle()
    }

    /// "Attach to a new chat" (docs/10 screen 21), only for users of Agents.
    private var attachToChat: ((Workspace) -> Void)? {
        guard session.canUseAgents == true else { return nil }
        return { workspace in
            newChatWorkspace = workspace
            showsNewChat = true
        }
    }

    /// Opens the new chat page for a link, never sending it. A debug link
    /// needs the experiments first (`AgentCreatePage.tsx:184-197`).
    private func openPendingLink() {
        guard let link = pendingLink, !link.needsExperiments || session.areExperimentsSettled else { return }
        pendingLink = nil
        let prefill = link.prefill(debugEnabled: session.experiments.contains(.enableAIWorkspaceDebug))
        newChatWorkspace = nil
        newChatProject = nil
        newChatVoiceMode = false
        newChatDebugBuildID = nil
        newChatLinkPrompt = nil
        switch prefill {
        case .debugBuild(let id): newChatDebugBuildID = id
        case .prompt(let text): newChatLinkPrompt = text
        case nil: break
        }
        newChatGeneration += 1
        showsNewChat = true
    }

    /// "Debug with Coder Agents" (`WorkspaceBuildFailedAlert.tsx:22-23`).
    /// The web opens the new chat page in a new tab; here it covers the app.
    private var debugBuild: ((WorkspaceBuild) -> Void)? {
        guard session.canDebugBuilds else { return nil }
        return { build in
            newChatDebugBuildID = build.id
            showsNewChat = true
        }
    }

    /// `shouldNavigateAfterArchive` (`agentWorkspaceUtils.ts:84-95`): leave
    /// the conversation when it is the archived chat or one of its sub-agents.
    private func leaveArchivedChat(_ archivedID: String, cache: QueryCache) {
        guard let activeID = agentsPath.last?.chatID else { return }
        let rootID = cache.data(.chatEntity(chatID: activeID), as: Chat.self)?.rootChatID
        if activeID == archivedID || rootID == archivedID { agentsPath = [] }
    }
}

/// One open conversation over models the shell keeps across layouts.
private struct ChatScreen: View {
    private struct AutomationLoadKey: Equatable {
        let chatID: String
        let organizationID: String?
        let automationID: String?
        let isOffline: Bool
        let isOffered: Bool
    }

    let session: SignedInSession
    let models: ChatScreenModels
    let attachments: AttachmentLoader
    let actions: ChatActionsModel
    let onOpenChat: (String) -> Void
    let onOpenAutomation: (AutomationRef) -> Void
    let onOpenParent: (String) -> Void
    let onViewWorkspace: (Workspace) -> Void

    var body: some View {
        @Bindable var models = models
        ConversationWithPanel(
            panel: models.panel,
            bridge: models.bridge,
            showsSheet: $models.showsPanelSheet,
            runsWatchers: false,
            attachments: models.panelAttachments,
            overview: models.overview,
            automations: automations,
            onOpenChat: onOpenChat,
            onViewWorkspace: onViewWorkspace
        ) { isPanelOpen in
            ConversationView(
                model: models.conversation,
                composer: models.composer,
                attachments: attachments,
                context: toolContext,
                workspaceName: models.panel.workspaceName,
                workspaceMenu: conversationWorkspaceMenu(panel: models.panel, isPanelOpen: isPanelOpen, onViewWorkspace: onViewWorkspace),
                chatActions: { [actions] chat, status in
                    AnyView(ChatActionsMenuContent(chat: chat, surface: .topBar, actions: actions, liveStatus: status))
                },
                onOpenParent: onOpenParent,
                unarchive: .actions(actions),
                isPanelOpen: isPanelOpen,
                runsModel: false
            )
        }
        .task(id: automationLoadKey) { await loadLinkedAutomations() }
        .task(id: models.conversation.chat?.organizationID) {
            if let organizationID = models.conversation.chat?.organizationID {
                actions.checkShareAuthorization(organizationIDs: [organizationID])
            }
        }
        .environment(\.openToolPreview, OpenToolPreviewAction { [panel = models.panel] target in
            panel.openPreview(target)
        })
    }

    private var offersAutomations: Bool { session.experiments.contains(.chatAutomations) && !session.isDemo }

    private var automations: ChatOverviewAutomations? {
        guard offersAutomations, let chat = models.conversation.chat else { return nil }
        let linked = models.linkedAutomations
        return ChatOverviewAutomations(
            rows: (linked.rows ?? []).map { row in
                .init(
                    id: row.id, name: row.name, isScheduled: row.kind == .schedule,
                    isPaused: !row.isEnabled, createdChat: row.id == chat.automationID
                )
            },
            failed: linked.failed,
            isLoading: linked.isLoading,
            retry: { if !linked.isLoading { Task { await loadLinkedAutomations() } } },
            open: { id in
                onOpenAutomation(AutomationRef(organizationID: chat.organizationID, id: id))
            }
        )
    }

    private var automationLoadKey: AutomationLoadKey {
        AutomationLoadKey(
            chatID: models.chatID,
            organizationID: models.conversation.chat?.organizationID,
            automationID: models.conversation.chat?.automationID,
            isOffline: session.agentsList.isOffline,
            isOffered: offersAutomations
        )
    }

    private func loadLinkedAutomations() async {
        guard let chat = models.conversation.chat,
              offersAutomations,
              !session.agentsList.isOffline else { return }
        await models.linkedAutomations.load(
            chatID: chat.id, organizationID: chat.organizationID, automationID: chat.automationID
        )
    }

    private var toolContext: ToolPresentationContext {
        var context = ToolPresentationContext()
        context.previewAccess = session.previewAccess(models.panel)
        return context
    }
}

/// Screen 09, built once per presentation.
private struct NewChatScreen: View {
    let sharesFrom: AppModel?
    @State private var model: NewChatModel
    let startsDictation: Bool
    @State private var startedDictation = false
    let onClose: () -> Void
    let onCreated: (Chat, CreatedFirstMessage?) -> Void

    init(
        sharesFrom: AppModel?,
        session: SignedInSession,
        workspace: Workspace?,
        project: ChatProject?,
        startsDictation: Bool = false,
        debugBuildID: String? = nil,
        linkPrompt: String? = nil,
        onClose: @escaping () -> Void,
        onCreated: @escaping (Chat, CreatedFirstMessage?) -> Void
    ) {
        self.sharesFrom = sharesFrom
        self.startsDictation = startsDictation
        let model = session.makeNewChat(project: project, debugBuildID: debugBuildID, linkPrompt: linkPrompt)
        if let workspace, model.selectedWorkspaceID != workspace.id { model.toggleWorkspace(workspace) }
        _model = State(initialValue: model)
        self.onClose = onClose
        self.onCreated = onCreated
    }

    var body: some View {
        NewChatView(model: model, onClose: onClose) { chat in
            onCreated(chat, model.createdFirstMessage.flatMap { $0.chatID == chat.id ? $0 : nil })
        }
            .takesShares(from: sharesFrom, into: model)
            .onChange(of: model.isInputDisabled, initial: true) { _, disabled in
                // Once the page has loaded, as the mic button allows.
                guard startsDictation, !startedDictation, !disabled, model.dictation.isSupported else { return }
                startedDictation = true
                model.startDictation()
            }
    }
}

/// Screen 16, built once per push.
private struct ProjectScreen: View {
    @State private var model: ProjectPageModel
    private let actions: ChatActionsModel
    let onOpenChat: (Chat) -> Void
    let onNewChat: (ChatProject) -> Void
    let onDeleted: () -> Void

    init(
        session: SignedInSession,
        projectID: String,
        onOpenChat: @escaping (Chat) -> Void,
        onNewChat: @escaping (ChatProject) -> Void,
        onDeleted: @escaping () -> Void
    ) {
        _model = State(initialValue: ProjectPageModel(
            projectID: projectID,
            cache: session.cache,
            service: session.projectsService,
            currentUserID: session.account.userID,
            pins: session.pins
        ))
        actions = session.chatActions
        self.onOpenChat = onOpenChat
        self.onNewChat = onNewChat
        self.onDeleted = onDeleted
    }

    var body: some View {
        ProjectPageView(
            model: model,
            onOpenChat: onOpenChat,
            onNewChat: onNewChat,
            chatMenu: { [actions] chat in AnyView(ChatActionsMenuContent(chat: chat, surface: .projectRow, actions: actions)) },
            onDeleted: onDeleted
        )
    }
}

/// Screen 22, built once per push.
private struct WorkspaceScreen: View {
    @State private var model: WorkspaceDetailModel
    let onAttachToChat: ((Workspace) -> Void)?
    let onDebugBuild: ((WorkspaceBuild) -> Void)?
    let onOpenChat: (Chat) -> Void
    let onDeleted: () -> Void

    init(
        session: SignedInSession,
        route: SignedInShell.WorkspaceRoute,
        onAttachToChat: ((Workspace) -> Void)?,
        onDebugBuild: ((WorkspaceBuild) -> Void)?,
        onOpenChat: @escaping (Chat) -> Void,
        onDeleted: @escaping () -> Void
    ) {
        _model = State(initialValue: WorkspaceDetailModel(
            ownerName: route.owner,
            workspaceName: route.name,
            actions: session.workspaceActions,
            service: session.workspacesService,
            canUseAgents: session.canUseAgents == true
        ))
        self.onAttachToChat = onAttachToChat
        self.onDebugBuild = onDebugBuild
        self.onOpenChat = onOpenChat
        self.onDeleted = onDeleted
    }

    var body: some View {
        WorkspaceDetailView(
            model: model, onAttachToChat: onAttachToChat, onOpenChat: onOpenChat, onDebugBuild: onDebugBuild, onDeleted: onDeleted
        )
    }
}

extension ConversationUnarchive {
    /// The header menu's rule and mutation (`ChatMenu.showsUnarchive`).
    static func actions(_ actions: ChatActionsModel) -> ConversationUnarchive {
        ConversationUnarchive(
            isAllowed: { actions.menu(for: $0, surface: .topBar).showsUnarchive },
            perform: { await actions.settleUnarchive($0) }
        )
    }
}

/// The round button beside the tab bar. The system hides its title, VoiceOver
/// and the large content viewer read it.
struct ShellActionLabel: View {
    let createsWorkspace: Bool

    var body: some View {
        if createsWorkspace {
            Label("New workspace", image: "coder.workspace.new")
        } else {
            Label("New chat", systemImage: "square.and.pencil")
        }
    }
}
