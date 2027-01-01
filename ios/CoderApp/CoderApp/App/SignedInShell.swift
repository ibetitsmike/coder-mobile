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

/// Phones have the bar's tabs, with Settings over them (DECISIONS O19); wide
/// layouts have Agents, Workspaces and Settings (docs/10). Agents and Workspaces fill in with their
/// milestones; when the user may not use Agents the app opens on Workspaces
/// (docs/10 screen 06).
struct SignedInShell: View {
    enum TabID: String, Hashable {
        case agents
        /// Only on compact; regular shows projects in Agents.
        case projects
        /// Only on compact; regular shows automations in Settings.
        case automations
        case workspaces
        case settings
    }

    @Bindable var app: AppModel
    let session: SignedInSession
    @State private var place = ShellPlace()
    @State private var showingSwitcher = false
    @State private var showsNewChat = false
    @State private var showsNewWorkspace = false
    @State private var workspacesPath: [WorkspaceRoute] = []
    @State private var showsTemplateUnavailable = false
    /// What the new chat page opens with.
    @State private var newChatPage = NewChatPage()
    @State private var newProjectForm: ProjectFormModel?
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
    /// The inbox: the regular top bar's popover, a sheet on compact.
    @State private var showsInbox = false
    @SceneStorage(PanelPreference.openKey) private var prefersPanelOpen = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.shellLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsKeyboard = false
    @State private var windowAnchor = WindowAnchor()
    @State private var barTucking = BarTucking()
    @Environment(\.usesTightShell) private var usesTightShell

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
        // `-CoderOpenNewProject YES`, `-CoderOpenInbox YES` and
        // `-CoderOpenAccountPanel YES` reach screens
        // that HID taps cannot, such as the closed Duo's.
        var initialPlace = ShellPlace()
        if let tab = UserDefaults.standard.string(forKey: "CoderInitialTab").flatMap(TabID.init) { initialPlace.tab = tab }
        initialPlace.showsPanel = UserDefaults.standard.bool(forKey: "CoderOpenAccountPanel")
        _place = State(initialValue: initialPlace)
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
        .background { WindowAnchorView(anchor: windowAnchor) }
        // Here and not on the tabs, because a keyboard can close after the layout changed.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in showsKeyboard = windowAnchor.isEditing }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in showsKeyboard = false }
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
        .onChange(of: place.agents.last?.chatID) { _, id in
            if restored { savedChatID = id }
            if id != restoringChatID { restoringChatID = nil }
        }
        .onDisappear {
            guard session.store.isEnded else { return }
            savedChatID = nil
            automationDraft = nil
        }
        .sheet(isPresented: $showsJump) {
            JumpSearchView(session: session, openChat: { id in
                showsJump = false
                follow(.chat(id: id, voiceMode: false))
            }, openWorkspace: { workspace in
                showsJump = false
                place.show(.workspaces)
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
        .onChange(of: showsNewChat) { _, shown in
            if shown { place.showsPanel = false }
        }
        .fullScreenCover(isPresented: $showsNewChat, onDismiss: {
            // One that came in while the page was sending.
            if shares?.hasShares == true { showsNewChat = true }
        }) {
            NewChatScreen(
                sharesFrom: shares,
                session: session,
                page: newChatPage,
                onClose: {
                    shares?.discardShares()
                    showsNewChat = false
                }
            ) { chat, firstMessage in
                showsNewChat = false
                if let firstMessage { chatScreens.showFirstMessage(firstMessage) }
                if newChatPage.voiceMode { chatScreens.presentVoiceMode(chat.id) }
                // The chat is in place under the cover as it slides down; an
                // animated push would show the list beside it.
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    if case .project(let projectID) = place.path.last, projectID == chat.projectID {
                        let stack: ShellPlace.Stack = place.tab == .projects ? \.projects : \.agents
                        place.show(place.tab)
                        place[keyPath: stack].append(.chat(chat.id))
                    } else {
                        openChat(chat.id)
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
            openChat(chat.id)
        }
        .onChange(of: session.canUseAgents) { _, canUseAgents in
            if canUseAgents == false { place.leaveAgents() }
        }
        .chatActionsPresentations(session.chatActions)
        .onChange(of: showsNewChat) { _, shows in
            if !shows { newChatPage = NewChatPage() }
        }
        .onChange(of: automationForms.draftText) { _, text in
            if automationDraftRestored, !session.store.isEnded {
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
            closeLists()
            if app.hasShares { newChat() }
        }
        .onChange(of: place.openChatIDs, initial: true) { _, ids in
            chatScreens.retain(only: ids)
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
            place.show(.workspaces)
            let route = WorkspaceRoute(owner: request.ownerName, name: request.workspaceName)
            if workspacesPath.first != route { workspacesPath = [route] }
        }
        // Leaving the tab leaves Select mode (a run keeps going).
        .onChange(of: place) { _, place in
            if place.tab != .workspaces || place.showsSettings { session.workspaceBatch.end() }
            barTucking.show()
        }
        .onChange(of: layout, initial: true) { old, new in
            place.fold(into: new, settings: settingsNavigation)
            if old != new {
                showsInbox = false
                barTucking.show()
            }
            foldPanel(into: new)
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
        .environment(\.accountButton, accountButton {
            switch layout {
            case .compact:
                endEditing()
                place.showsPanel = true
            case .regular: showingSwitcher = true
            }
        })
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

    private var barTabs: [BottomBarTab] {
        BottomBarTab.allCases.filter { $0 != .automations || session.offersAutomations }
    }

    private var showsBar: Bool {
        guard !showsKeyboard else { return false }
        return switch place.tab {
        case .agents, .projects: place.path.isEmpty
        case .automations: place.visibleChatID == nil
        case .workspaces: workspacesPath.isEmpty && !session.workspaceBatch.isSelecting
        case .settings: false
        }
    }

    private var barPage: BarPage {
        if place.tab == .automations, !place.automations.isEmpty { return .automation }
        return .list(barTab)
    }

    private var barTab: BottomBarTab { BottomBarTab.allCases.first { $0.id == place.tab } ?? .chats }

    private var barTransition: AnyTransition {
        if reduceMotion { return .identity }
        // The bar of the closed Duo fills the window for the layout.
        let leaves: AnyTransition = usesTightShell ? .offset(y: ShellBottomBar.tightRoom(withButton: true)) : .move(edge: .bottom)
        return leaves.combined(with: .opacity)
    }

    /// The button above the bar, for those who may create one.
    private var create: ShellBottomBar.Create? {
        switch place.tab {
        case .agents where session.canUseAgents != false:
            .init(title: "New chat", action: newChat)
        case .projects where session.projectsList.canCreate:
            .init(title: "New project") { session.projectsList.presentCreateForm() }
        case .automations where place.automations.isEmpty && automationForms.canCreate:
            .init(title: "New automation", isEnabled: !session.agentsList.isOffline) { automationForms.create() }
        case .workspaces where session.workspaceTemplates.canCreate:
            .init(title: "New workspace") { showsNewWorkspace = true }
        default: nil
        }
    }

    private func select(_ tab: BottomBarTab) {
        if tab.id != place.tab {
            place.show(tab.id)
        } else if tab == .automations, !place.automations.isEmpty {
            place.automations = []
        } else {
            scrollVisibleListToTop(in: windowAnchor.window, animated: !reduceMotion)
        }
    }

    private var compactTabs: some View {
        ZStack {
            ZStack(alignment: .bottom) {
                TabView(selection: $place.tab) {
                    Tab(value: TabID.agents) {
                        stack(\.agents) { agentsList.bottomBarRoom(.list(.chats)) }
                    }
                    Tab(value: TabID.projects) {
                        stack(\.projects) {
                            projectsRoot.bottomBarRoom(.list(.projects))
                        }
                    }
                    if let automationsPage = automationsPage(in: \.automations) {
                        Tab(value: TabID.automations) {
                            stack(\.automations) {
                                automationsPage().bottomBarRoom(.list(.automations))
                            }
                        }
                    }
                    Tab(value: TabID.workspaces) {
                        NavigationStack(path: $workspacesPath) {
                            workspacesList
                                .bottomBarRoom(.list(.workspaces))
                                .navigationDestination(for: WorkspaceRoute.self) { route in
                                    // A link replacing the open workspace keeps the
                                    // destination's place in the stack, and with it the
                                    // old screen's state, unless the identity changes.
                                    workspaceScreen(route).id(route)
                                }
                        }
                        .workspaceActionsPresentations(session.workspaceActions)
                    }
                }
                if showsBar {
                    ShellBottomBar(
                        tabs: barTabs, selection: barTab,
                        needsYou: session.agentsList.needsYouCount, create: create, tucking: barTucking, onSelect: select
                    )
                    .ignoresSafeArea(.keyboard)
                    .transition(barTransition)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: showsBar)
            .environment(\.barTucking, barTucking)
            .onChange(of: barPage, initial: true) { _, page in barTucking.page = page }
            // Back from a page, and after the keyboard.
            .onChange(of: showsBar) { barTucking.show() }
            .accessibilityHidden(place.showsSettings || place.showsPanel)
            .onAppear {
                if session.canUseAgents != false { session.agentsList.start() }
            }
            .task(id: session.account.username) {
                if !session.isDemo { await session.usageIndicator.observe(username: session.account.username) }
            }
            .onChange(of: session.offersAutomations) { _, offers in
                if !offers, place.tab == .automations { place.tab = .agents }
            }
            SettingsLayer(isShown: place.showsSettings, canSwipe: settingsNavigation.compactPath.isEmpty, onClose: { place.closeSettings() }) {
                NavigationStack(path: $settingsNavigation.compactPath) {
                    settingsView(selection: nil, onClose: { place.closeSettings() })
                }
                .environment(\.accountButton, accountButton { showingSwitcher = true })
            }
            AccountPanel(
                isShown: place.showsPanel,
                name: accountName,
                username: session.account.username,
                host: session.account.deployment.displayHost,
                picture: session.account.picture,
                usage: session.usageIndicator,
                unreadCount: session.inbox.unreadCount,
                actions: AccountPanel.Actions(
                    close: { place.showsPanel = false },
                    switchDeployment: { place.showsPanel = false; showingSwitcher = true },
                    openInbox: { place.showsPanel = false; showsInbox = true },
                    openSettings: openSettings,
                    signOut: { await app.signOut() },
                    exitDemo: exitDemo
                )
            )
        }
        .sheet(isPresented: $showsInbox) {
            NavigationStack {
                inboxView.toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showsInbox = false } }
                }
            }
        }
    }

    private func stack(_ stack: ShellPlace.Stack, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: Binding { place[keyPath: stack] } set: { place[keyPath: stack] = $0 }) {
            root().navigationDestination(for: AgentsRoute.self) { agentsDestination($0, in: stack) }
        }
    }

    private var projectsRoot: some View {
        ProjectsListView(model: session.projectsList) { place.projects.append(.project($0.id)) }
    }

    private func accountButton(open: @escaping @MainActor () -> Void) -> AccountButtonContext {
        AccountButtonContext(
            name: accountName, host: session.account.deployment.displayHost, picture: session.account.picture,
            isNearLimit: !session.isDemo && !session.agentsList.isOffline && session.usageIndicator.isNearLimit, open: open
        )
    }

    /// The keyboard of the covered page would otherwise stay over the panel or Settings.
    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: Regular

    private var regularShell: some View {
        RegularShellFrame(selection: $place.tab, onReselect: reselectTab) {
            SidebarControls(
                collapsed: listCollapsed,
                badge: sidebarBadge,
                toggle: toggleSidebar,
                showsNewChat: place.tab == .agents && !isProjectsContext && session.canUseAgents != false,
                newChat: newChat
            )
        } trailing: {
            regularTrailingControls
        } content: {
            Group {
                switch place.tab {
                case .agents, .projects, .automations: regularAgents
                case .workspaces: regularWorkspaces
                case .settings: regularSettings
                }
            }
            .modifier(PaneKeyboard(keys: keys, hasChat: visibleChatID != nil,
                                   canCompose: place.tab == .agents && !isProjectsContext,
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
            && !session.usageIndicator.sections.isEmpty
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
            place.show(.workspaces)
            workspacesPath = [WorkspaceRoute(owner: owner, name: name)]
        case .chat(let id):
            guard session.canUseAgents != false else { return }
            openChat(id)
        case .agents:
            guard session.canUseAgents != false else { return }
            place.show(.agents)
            place.agents = []
        case .workspaces(let filter):
            place.show(.workspaces)
            workspacesPath = []
            if let filter { session.workspacesList.setQuery(filter) }
        case .browser(let url):
            openURL(url)
        }
    }

    private func openSettings() {
        showsInbox = false
        if layout == .compact {
            if !place.showsSettings { settingsNavigation.compactPath = [] }
            endEditing()
        }
        place.openSettings(in: layout)
    }

    /// The inbox's settings button: Notifications, which the demo has not.
    private var openNotificationSettings: (() -> Void)? {
        guard !session.isDemo else { return nil }
        return {
            openSettings()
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
                            onDeleted: { id in if selectedProjectID == id { place.agents = [.projects] } }
                        ) { project in
                            place.agents = [.projects, .project(project.id)]
                        }
                        .toolbar {
                            Button("New project", systemImage: "plus", action: session.projectsList.presentCreateForm)
                                .labelStyle(.titleAndIcon)
                                .disabled(!session.projectsList.canCreate)
                        }
                        .onChange(of: session.projectsList.tab) { _, tab in
                            // No row stays selected for a project the new tab does not list.
                            if let id = selectedProjectID, let projectTab = session.projectsList.tab(of: id), projectTab != tab {
                                place.agents = [.projects]
                            }
                        }
                    }
            }
        } detail: {
            NavigationStack(path: agentsDetailPath) {
                agentsDetailRoot
                    .navigationDestination(for: AgentsRoute.self) { agentsDestination($0, in: \.agents) }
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
            openSettings()
            settingsNavigation.openAPIKeys(sections: session.agentSettings.sections, defaultRoute: defaultSettingsRoute)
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
            onOpenChat: { chat in place.agents = [.chat(chat.id)] },
            onOpenProject: { project in place.agents = [.project(project.id)] },
            onNewProject: { newProjectForm = session.projectsList.makeCreateForm() },
            onManageProjects: {
                place.agents = [.projects]
            }
        )
    }

    @ViewBuilder
    private func agentsDestination(_ route: AgentsRoute, in stack: ShellPlace.Stack) -> some View {
        switch route {
        case .chat(let chatID):
            chatScreen(chatID, in: stack)
        case .automation(let ref):
            let page = automationPage(ref: ref, known: session.automations.rows.first { $0.ref == ref }, in: stack)
            // The bar stays on this page in its own tab only.
            if stack == \.automations { page.bottomBarRoom(.automation) } else { page }
        case .projects:
            projectsRoot
        case .project(let projectID):
            ProjectScreen(
                session: session,
                projectID: projectID,
                onOpenChat: { chat in place[keyPath: stack].append(.chat(chat.id)) },
                onNewChat: { project in
                    newChatPage.project = project
                    showsNewChat = true
                },
                onDeleted: {
                    place[keyPath: stack] = []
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

    private func chatScreen(_ chatID: String, in stack: ShellPlace.Stack) -> some View {
        let models = chatScreens.models(for: chatID, isOnPath: place.openChatIDs.contains(chatID))
        return ChatScreen(
            session: session,
            models: models,
            attachments: session.attachments,
            actions: session.chatActions,
            onOpenChat: { place[keyPath: stack].append(.chat($0)) },
            onOpenAutomation: { place[keyPath: stack].append(.automation($0)) },
            onOpenParent: { place[keyPath: stack] = AgentsRoute.openingParent($0, in: place[keyPath: stack]) }
        ) { workspace in
            place.show(.workspaces)
            openWorkspace(workspace)
        }
        .onChange(of: shares?.hasShare(forChat: chatID) == true && models.composer.canTakeShare, initial: true) { _, takes in
            if takes { app.takeShares(into: models.composer) }
        }
        .onChange(of: suggestedTitle(models), initial: true) { _, title in
            if let title, app.sharedSession === session { ShareSuggestions.donate(chatID: chatID, title: title, accountID: session.notificationID) }
        }
        .onChange(of: restoringChatID == chatID ? models.conversation.pageState : nil, initial: true) { _, state in
            guard let state, state != .loading, place.agents == [.chat(chatID)] else { return }
            restoringChatID = nil
            if state == .notFound { place.agents = [] }
        }
        .environment(\.openToolLink, OpenToolLinkAction { link in
            switch link {
            case .chat(let id):
                place[keyPath: stack].append(.chat(id))
            case .workspace(let owner, let name):
                place.show(.workspaces)
                workspacesPath = [WorkspaceRoute(owner: owner, name: name)]
            case .template(let name):
                // The app has no template screen, so the web page opens.
                openURL(session.account.deployment.baseURL.appending(path: "templates").appending(path: name))
            }
        })
        .environment(\.openWorkspaces, OpenWorkspacesAction {
            place.show(.workspaces)
            workspacesPath = []
        })
        .environment(\.openAPIKeysSettings, openAPIKeysSettings)
        .id(chatID)
    }

    /// How many of the path's leading routes the regular layout shows as
    /// the detail pane's root: a chat, an automation, or a project (after "See all").
    private var agentsDetailRootCount: Int {
        switch place.agents.first {
        case .chat, .project, .automation: 1
        case .projects: place.agents.count > 1 ? 2 : 1
        case nil: 0
        }
    }

    private var agentsDetailPath: Binding<[AgentsRoute]> {
        let count = agentsDetailRootCount
        return Binding {
            Array(place.agents.dropFirst(count))
        } set: { rest in
            place.agents = Array(place.agents.prefix(count)) + rest
        }
    }

    @ViewBuilder
    private var agentsDetailRoot: some View {
        let count = agentsDetailRootCount
        if count > 0, let root = place.agents.prefix(count).last, root != .projects {
            agentsDestination(root, in: \.agents).id(root)
        } else {
            ChatStartPage(session: session, sharesFrom: showsNewChat ? nil : shares, openChat: { id in
                              // One that came in while the page was sending gets a
                              // new page; the sent one takes nothing more.
                              if shares?.hasShares == true {
                                  startPageGeneration += 1
                              } else {
                                  place.agents = [.chat(id)]
                              }
                          },
                          openSearch: { showsJump = true }, showFirstMessage: chatScreens.showFirstMessage)
                .environment(\.openAPIKeysSettings, openAPIKeysSettings)
                .id(session.agentsList.scopedProject?.id)
                .id(startPageGeneration)
        }
    }

    private var visibleChatID: String? { place.visibleChatID }

    private var selectedProjectID: String? {
        place.agents.lazy.compactMap { route -> String? in
            if case .project(let id) = route { id } else { nil }
        }.first
    }

    private var isProjectsContext: Bool {
        switch place.agents.first {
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
            if path.isEmpty { place.agents = [] }
        }
    }

    /// Tapping the selected tab returns to its root, as a tab bar does:
    /// for Agents, from the projects back to the chat list.
    private func reselectTab(_ tab: TabID) {
        guard tab == .agents, isProjectsContext else { return }
        withAnimation { place.agents = [] }
    }

    private func toggleSidebar() {
        withAnimation { listCollapsed.toggle() }
    }

    private var sidebarBadge: String? {
        guard listCollapsed, place.tab == .agents else { return nil }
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
        for chatID in place.openChatIDs {
            chatScreens.existing(chatID)?.showsPanelSheet = chatID == visibleChatID && layout == .compact && prefersPanelOpen
        }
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
                place.show(.agents)
                place.agents = [.chat(chatID)]
            },
            batch: session.workspaceBatch,
            templates: session.workspaceTemplates
        )
        .onAppear { session.agentsList.startWatching() }
    }

    private func workspaceScreen(_ route: WorkspaceRoute) -> some View {
        WorkspaceScreen(session: session, route: route, onAttachToChat: attachToChat, onDebugBuild: debugBuild) { chat in
            openChat(chat.id)
        } onDeleted: {
            if workspacesPath.first == route { workspacesPath = [] }
        }
    }

    private func workspaceID(_ route: WorkspaceRoute?) -> String? { listedWorkspace(route)?.id }

    private func listedWorkspace(_ route: WorkspaceRoute?) -> Workspace? {
        guard let route else { return nil }
        return session.workspacesList.workspaces?.first { $0.ownerName == route.owner && $0.name == route.name }
    }

    private func settingsView(selection: Binding<SettingsView.Route?>?, onClose: (() -> Void)? = nil) -> SettingsView {
        let opensAutomations: (() -> Void)? = layout == .compact ? { openAutomations() } : nil
        return SettingsView(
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
            automations: automationsPage(in: \.agents),
            onOpenAutomations: opensAutomations,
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
            onClose: onClose,
            selection: selection
        )
    }

    private func openAutomations() {
        place.show(.automations)
        place.automations = []
    }

    private func openChat(_ id: String) {
        place.show(.agents)
        place.agents = [.chat(id)]
    }

    /// A chat opens over the automation in its tab, elsewhere in Agents.
    private func automationChatOpener(in stack: ShellPlace.Stack) -> (String) -> Void {
        guard stack == \.automations else { return openChat }
        return { place.automations.append(.chat($0)) }
    }

    private func automationPage(ref: AutomationRef, known: Automation?, in stack: ShellPlace.Stack) -> AnyView {
        AnyView(AutomationPageView(
            feed: session.automations,
            acts: session.automationActs,
            forms: automationForms,
            ref: ref,
            known: known,
            userID: session.account.userID,
            isOffline: session.agentsList.isOffline,
            onOpenChat: automationChatOpener(in: stack)
        ))
    }

    private func automationsPage(in stack: ShellPlace.Stack) -> (() -> AnyView)? {
        guard session.offersAutomations else { return nil }
        let open: ((AutomationRef) -> Void)? = stack == \.automations ? { place.automations.append(.automation($0)) } : nil
        return {
            AnyView(AutomationsListView(
                feed: session.automations,
                acts: session.automationActs,
                forms: automationForms,
                userID: session.account.userID,
                isOffline: session.agentsList.isOffline,
                onOpenChat: automationChatOpener(in: stack),
                onOpen: open
            ) { ref, known in
                automationPage(ref: ref, known: known, in: stack)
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
        closeLists()
        switch route {
        case .chat(let id, let voiceMode):
            showsNewChat = false
            place.show(.agents)
            if voiceMode { chatScreens.presentVoiceMode(id) }
            place.agents = [.chat(id)]
        case .newChat(let voiceMode):
            newChatPage.voiceMode = voiceMode
            showsNewChat = true
        case .agents:
            showsNewChat = false
            place.show(.agents)
        case .workspaces:
            showsNewChat = false
            place.show(.workspaces)
        case .newChatLink(let link):
            pendingLink = link
            openPendingLink()
        case .workspace(let id):
            Task {
                guard let workspace = try? await session.client.send(API.getWorkspace(workspaceID: id)) else { return }
                place.show(.workspaces)
                openWorkspace(workspace)
            }
        }
    }

    /// The sheets that only lead to another page. They would cover one that opens from outside the app.
    private func closeLists() {
        showsInbox = false
        showsJump = false
        showingSwitcher = false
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
            place.show(.agents)
            place.agents = []
            Task { @MainActor in
                await Task.yield()
                keys.focus(.content)
            }
            return
        }
        showsNewChat = true
    }

    private func openInWindow(_ destination: WindowTarget.Destination) {
        openWindow(value: WindowTarget(deployment: session.account.deployment.rawValue,
                                       userID: session.account.userID, destination: destination))
    }

    private func restoreWindow() {
        guard !restored else { return }
        restored = true
        guard place.agents.isEmpty, workspacesPath.isEmpty, session.externalRoute == nil else { return }
        if let target = windowTarget, target.deployment == session.account.deployment.rawValue,
           target.userID == session.account.userID {
            switch target.destination {
            case .chat(let id):
                restoringChatID = savedChatID
                follow(.chat(id: savedChatID ?? id, voiceMode: false))
            case .workspace(let id): follow(.workspace(id: id))
            }
        } else if layout == .regular, place.tab == .agents, let savedChatID {
            restoringChatID = savedChatID
            follow(.chat(id: savedChatID, voiceMode: false))
        }
    }

    private func perform(_ action: ShellActions.Action) {
        switch action {
        case .newChat: newChat()
        case .jump:
            place.showsPanel = false
            if layout == .regular { showsJump.toggle() } else { toggleSearch() }
        case .settings: openSettings()
        case .agents: if session.canUseAgents != false { place.show(.agents) }
        case .workspaces: place.show(.workspaces)
        case .sidebar: if layout == .regular { toggleSidebar() }
        case .inspector: keys.inspector += 1
        case .find:
            guard layout == .regular else { toggleSearch(); return }
            if place.tab == .settings || isProjectsContext && place.tab == .agents {
                place.show(session.canUseAgents == false ? .workspaces : .agents)
                place.agents = []
            }
            listCollapsed = false
            Task { @MainActor in
                await Task.yield()
                keys.find += 1
            }
        case .previousChat, .nextChat:
            guard place.tab == .agents, !isProjectsContext else { return }
            keys.cycle += action == .nextChat ? 1 : -1
        case .top, .latest:
            guard visibleChatID != nil, !(keys.responder is UITextInput) else { return }
            keys.scroll = TranscriptScrollRequest(action == .top ? .top : .latest)
        }
    }

    /// docs/07 section 10: Mod+K toggles chat search.
    private func toggleSearch() {
        guard session.canUseAgents != false else { return }
        place.show(.agents)
        session.agentsList.isSearchPresented.toggle()
    }

    /// "Attach to a new chat" (docs/10 screen 21), only for users of Agents.
    private var attachToChat: ((Workspace) -> Void)? {
        guard session.canUseAgents == true else { return nil }
        return { workspace in
            newChatPage.workspace = workspace
            showsNewChat = true
        }
    }

    /// Opens the new chat page for a link, never sending it. A debug link
    /// needs the experiments first (`AgentCreatePage.tsx:184-197`).
    private func openPendingLink() {
        guard let link = pendingLink, !link.needsExperiments || session.areExperimentsSettled else { return }
        pendingLink = nil
        let prefill = link.prefill(debugEnabled: session.experiments.contains(.enableAIWorkspaceDebug))
        newChatPage = NewChatPage(prefill: prefill)
        newChatGeneration += 1
        showsNewChat = true
    }

    /// "Debug with Coder Agents" (`WorkspaceBuildFailedAlert.tsx:22-23`).
    /// The web opens the new chat page in a new tab; here it covers the app.
    private var debugBuild: ((WorkspaceBuild) -> Void)? {
        guard session.canDebugBuilds else { return nil }
        return { build in
            newChatPage.prefill = .debugBuild(build.id)
            showsNewChat = true
        }
    }

    /// `shouldNavigateAfterArchive` (`agentWorkspaceUtils.ts:84-95`): leave
    /// the conversation when it is the archived chat or one of its sub-agents.
    private func leaveArchivedChat(_ archivedID: String, cache: QueryCache) {
        place.leaveChats { id in
            id == archivedID || cache.data(.chatEntity(chatID: id), as: Chat.self)?.rootChatID == archivedID
        }
    }
}
