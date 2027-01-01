import AgentsFeature
import AutomationsFeature
import CoderAPI
import CoderAuth
import CoderDemo
import CoderModels
import CoderNotifications
import DesignKit
import ConversationFeature
import Foundation
import Observation
import ProjectsFeature
import OnboardingFeature
import PanelFeature
import PortsFeature
import os
import QueryCache
import SettingsFeature
import TerminalKit
import UIKit
import UsageKit
import WorkspacesFeature

/// A destination asked for from outside the app.
enum ExternalRoute: Equatable {
    case chat(id: String, voiceMode: Bool)
    /// The new chat page; with `voiceMode` it dictates the prompt and opens
    /// voice mode on the chat it creates.
    case newChat(voiceMode: Bool)
    /// A workspace from a build failure notification.
    case workspace(id: String)
    /// The Agents tab, from a notification without a link.
    case agents
    /// The Workspaces tab, from the app icon's quick action.
    case workspaces
    /// `coder-ios://agents?prompt=...` or `?debug_workspace_build=...`, the
    /// web's `/agents` deep link. It names no deployment, so it opens on the
    /// current one.
    case newChatLink(NewChatLink)
}

/// One signed-in deployment and what the post-sign-in bootstrap learned
/// (docs/03 section 5).
@MainActor
@Observable
final class SignedInSession: Identifiable {
    private(set) var account: SavedAccount
    let client: APIClient
    /// Set for the built-in demo, whose client reaches this in-process
    /// deployment only. A demo session is never saved or restored, posts no
    /// notification, and nothing outside the app's own screens can act on it
    /// (`AppModel.accountSession`).
    let demo: DemoServer?
    /// `createChat` from the authcheck request; nil until it answers.
    private(set) var canUseAgents: Bool?
    /// The deployment's enabled experiments, fetched once per session as
    /// the web's dashboard does; empty until they load.
    private(set) var experiments: [Experiment] = []
    /// True once the experiments request answered or failed.
    private(set) var areExperimentsSettled = false
    /// What the experiments said last time until they answer, so the bar does not change at every start.
    private(set) var offersAutomations: Bool
    @ObservationIgnored private let defaults: UserDefaults
    /// One cache per signed-in deployment, dropped with the session.
    let cache = QueryCache()
    /// The project summaries and pins, shared by every screen that shows them.
    let pins: ProjectPins
    let agentsList: AgentsListModel
    let chatActions: ChatActionsModel
    let chatStores = ChatStoreRegistry()
    /// The open chats of each window. They run without a view, so nothing but `endChats` ends them with the session.
    @ObservationIgnored private let chatScreens = NSHashTable<ChatScreenStore>.weakObjects()
    @ObservationIgnored private(set) var hasEndedChats = false
    let attachments: AttachmentLoader
    let workspacesService: WorkspacesService
    let workspacesList: WorkspacesListModel
    let workspaceActions: WorkspaceActionsModel
    let fileTransfers: FileTransfers
    let workspaceBatch: WorkspaceBatchModel
    let workspaceTemplates: WorkspaceTemplatesModel
    let projectsService: ProjectsService
    let projectsList: ProjectsListModel
    let agentSettings: AgentSettingsModel
    let agentPreferences: AgentPreferencesModel
    let defaultSchedule: DefaultScheduleModel
    let automations: AutomationFeed
    let automationActs: AutomationActs
    let panelPreferences: PanelPreferences
    let notificationID: String
    let notifier: Notifier
    let notificationSettings: NotificationSettingsModel
    let inbox: InboxModel
    let usageIndicator: UsageIndicatorModel
    let icons: RemoteIconStore
    /// The workspace proxy region the session's links and terminals use.
    let proxies: WorkspaceProxyModel
    /// Where the composers keep drafts and their last choices. The demo's
    /// live in memory: the New chat draft has one key for every deployment,
    /// so a demo that wrote it would change the draft of a real one.
    let drafts: DraftStorage
    let portPreferences: PortProtocolPreference
    let store: SessionDefaults
    let uploads: BackgroundUploads
    @ObservationIgnored var inboxWatch: Task<Void, Never>?
    /// Where Siri, a shortcut or a control asked to go; the shell follows
    /// it once the app is unlocked and clears it.
    var externalRoute: ExternalRoute?

    nonisolated let id: DeploymentID

    var isDemo: Bool { demo != nil }
    private let copies: SavedCopies?
    private let savedChats: SavedChatList?
    private let savedWorkspaces: SavedWorkspaceList?
    fileprivate(set) var keepsChats: Bool
    var chatCopies: SavedCopies? { keepsChats ? copies : nil }
    var savedChatList: SavedChatList? { keepsChats ? savedChats : nil }
    var cannotSaveChats: Bool { keepsChats && copies?.isUnavailable == true }

    /// An `open_preview` panel tab's preview, framed on the deployment's
    /// origin with this account's web view storage.
    func makePreview(_ target: AppPreviewTarget) -> AppPreviewModel {
        AppPreviewModel(
            target: target,
            service: .live(client: client),
            deploymentURL: client.baseURL,
            dataStoreID: AppPreviewDataStore.identifier(deployment: account.deployment.rawValue, userID: account.userID),
            keepsWebView: true
        )
    }

    func keepChats(_ store: ChatScreenStore) { chatScreens.add(store) }

    /// A shell can still render on its way out. It starts no chat after this.
    func endChats() {
        hasEndedChats = true
        for store in chatScreens.allObjects { store.end() }
    }

    /// "Debug with Coder Agents" on a failed build.
    var canDebugBuilds: Bool {
        WorkspaceDetailModel.canDebugBuilds(experiments: experiments, canCreateChat: canUseAgents)
    }

    init(account: SavedAccount, client: APIClient, sequences: WorkspaceSequenceRegistry, demo: DemoServer? = nil,
        accounts: AccountDirectory? = nil, copies: SavedCopies? = nil, keepsChats: Bool = true, defaults: UserDefaults = .standard, store: SessionDefaults? = nil) {
        self.account = account
        id = account.deployment
        self.client = client
        self.demo = demo
        self.copies = copies
        savedChats = copies.map { SavedChatList(copies: $0) }
        savedWorkspaces = copies.map { SavedWorkspaceList(copies: $0) }
        self.keepsChats = keepsChats
        let store = store ?? SessionDefaults(defaults)
        self.store = store
        let scope = account.notificationScope
        drafts = demo == nil ? store.drafts(scope) : .inMemory()
        portPreferences = demo == nil ? store.ports(scope) : .inMemory()
        let fetcher = ImageFetcher.live(client: client)
        icons = RemoteIconStore(deployment: client.baseURL) { url in
            WebOrigin(url) == WebOrigin(fetcher.origin) ? try await fetcher.fetchSameOrigin(url) : try await fetcher.fetchExternal(url)
        }
        uploads = demo == nil ? .account(scope, storage: store.uploads) : BackgroundUploads(storage: .inMemory())
        let pins = ProjectPins(cache: cache, service: .live(client: client))
        self.pins = pins
        let agentsList = AgentsListModel(
            cache: cache, service: .live(client: client), currentUserID: account.userID,
            pins: pins
        )
        self.agentsList = agentsList
        self.defaults = defaults
        offersAutomations = accounts != nil && defaults.bool(forKey: Self.offersAutomationsKey(account))
        notificationID = demo == nil ? NotificationSchedule(scope: scope, defaults: defaults).deliveryID() : UUID().uuidString
        let notificationSettings = NotificationSettingsModel(
            scope: scope, defaults: defaults,
            // The demo never brings up the system's permission prompt.
            requestAuthorization: { [isDemo = demo != nil] in
                isDemo ? false : await LocalNotifications.shared.requestAuthorization()
            },
            onChange: { [notificationID] old, new in
                guard let session = AppModel.shared.accountSession, session.notificationID == notificationID else { return }
                session.notifier.settingsChanged(from: old, to: new)
                session.syncInboxWatch()
                if old.workingChats != new.workingChats {
                    if new.workingChats { Task { await session.syncActivities() } } else { AgentActivities.shared.end(accountID: notificationID) }
                }
                LocalNotifications.shared.scheduleRefresh()
            },
            onIntervalChange: { LocalNotifications.shared.scheduleRefresh() }
        )
        self.notificationSettings = notificationSettings
        inbox = InboxModel(service: .live(client: client))
        notifier = Self.makeNotifier(
            notificationID: notificationID, defaults: defaults,
            userID: account.userID, scope: scope, settings: notificationSettings, client: client, agentsList: agentsList
        )
        let activityAccount = AgentActivities.Account(account, id: notificationID)
        if demo == nil {
            agentsList.onWatchEvent = { [notifier, notificationSettings] in
                notifier.receive($0)
                AgentActivities.shared.receive($0, for: activityAccount, isOn: notificationSettings.settings.workingChats)
            }
            agentsList.onActivity = { [notifier] in notifier.receiveActivity($0) }
        }
        projectsService = .live(client: client)
        projectsList = ProjectsListModel(
            cache: cache,
            service: projectsService,
            currentUserID: account.userID,
            knownChats: { agentsList.loadedChats },
            pins: pins
        )
        usageIndicator = UsageIndicatorModel(cache: cache, service: .live(client: client))
        let settingsService = AgentSettingsService.live(client: client)
        agentSettings = AgentSettingsModel(cache: cache, service: settingsService, deploymentURL: account.deployment.baseURL)
        agentPreferences = AgentPreferencesModel(cache: cache, service: settingsService, userID: account.userID, isDemo: demo != nil)
        defaultSchedule = DefaultScheduleModel(
            service: DefaultScheduleService.live(client: client), timeZone: WorkspaceScheduleModel.deviceTimeZone
        )
        automations = AutomationFeed(service: AutomationsService.live(client: client, userID: account.userID))
        automationActs = AutomationActs(feed: automations)
        let chatActions = ChatActionsModel(
            cache: cache,
            service: .live(client: client),
            currentUserID: account.userID,
            deploymentURL: account.deployment.baseURL,
            pins: pins
        )
        panelPreferences = demo == nil ? store.panel(scope) : .userDefaults
        chatActions.onArchived = { [panelPreferences, notificationID] in
            ChatPanelModel.clearPersistedState(for: $0, preferences: panelPreferences)
            ShareSuggestions.forget(chatID: $0, accountID: notificationID)
        }
        self.chatActions = chatActions
        agentsList.markReadOnServer = { [weak chatActions] in chatActions?.markReadAfterVisit($0) }
        workspacesService = .live(client: client)
        let allowsHTTP = account.deployment.baseURL.scheme == "http"
        let proxies = WorkspaceProxyModel(
            service: WorkspaceProxyService(regions: workspacesService.regions, latency: .live(allowsHTTP: allowsHTTP)),
            // The demo is one region, and a choice saved under its URL
            // would outlive it.
            store: demo == nil ? store.proxyChoice(account.deployment) : .inMemory(),
            allowsHTTP: allowsHTTP
        )
        self.proxies = proxies
        let createsWorkspacesKey = Self.createsWorkspacesKey(account)
        workspaceTemplates = WorkspaceTemplatesModel(
            service: workspacesService, userID: account.userID, deploymentURL: account.deployment.baseURL, cache: cache,
            remembersCreate: accounts != nil && defaults.bool(forKey: createsWorkspacesKey),
            onAnswer: { answer in
                if let accounts {
                    Self.remember(answer, forKey: createsWorkspacesKey, account: account, accounts: accounts, defaults: defaults)
                }
            }
        )
        workspacesList = WorkspacesListModel(cache: cache, service: workspacesService, canUseAgents: false)
        let fileConnector: (@Sendable () -> FileConnector)?
        if demo == nil {
            fileConnector = {
                FileConnector.live(
                    client: client,
                    proxyBase: { proxies.proxyBaseURL() },
                    onProxyFailure: { proxies.proxyHandshakeFailed() }
                )
            }
        } else {
            fileConnector = nil
        }
        let fileTransfers = FileTransfers {
            SignedInSession.beginBackgroundTask("Workspace files", onExpire: $0)
        }
        self.fileTransfers = fileTransfers
        workspaceActions = WorkspaceActionsModel(
            cache: cache,
            service: workspacesService,
            deploymentURL: account.deployment.baseURL,
            isOwner: false,
            currentUserID: account.userID,
            registry: sequences,
            backgroundTask: SignedInSession.beginBackgroundTask,
            // The demo has no agent a terminal could reach.
            terminalService: demo == nil
                ? .live(client: client, proxyBase: { proxies.proxyBaseURL() }, onProxyFailure: { proxies.proxyHandshakeFailed() })
                : nil,
            fileConnector: fileConnector,
            fileTransfers: fileTransfers,
            proxies: proxies
        )
        attachments = .live(
            client: client,
            cache: .forAccount(deployment: account.deployment.rawValue, userID: account.userID)
        )
        workspaceBatch = WorkspaceBatchModel(
            list: workspacesList, actions: workspaceActions, allowsDelete: demo == nil,
            beginBackgroundTask: SignedInSession.beginBackgroundTask
        )
        agentsList.onWatchReconnect = { [weak self] in Task { await self?.syncActivities() } }
        agentsList.savedList = { [weak self] in self?.savedChatList }
        workspacesList.isServerUnreachable = { [weak agentsList] in agentsList?.isOffline ?? false }
        workspaceTemplates.isServerUnreachable = { [weak agentsList] in agentsList?.isOffline ?? false }
        workspaceActions.isServerUnreachable = { [weak agentsList] in agentsList?.isOffline ?? false }
        workspaceActions.listed = { [weak workspacesList] in workspacesList?.listed(owner: $0, name: $1) }
        workspacesList.savedList = { [weak self] in self.flatMap { $0.keepsChats ? $0.savedWorkspaces : nil } }
        chatActions.isOffline = { [weak agentsList] in agentsList?.isOffline ?? false }
    }

    /// The model of the New chat page.
    func makeNewChat(project: ChatProject? = nil, debugBuildID: String? = nil, linkPrompt: String? = nil) -> NewChatModel {
        let model = NewChatModel(
            service: .live(client: client),
            cache: cache,
            storage: drafts,
            entryProject: project,
            debugBuildID: debugBuildID,
            linkPrompt: linkPrompt,
            currentUserID: account.userID,
            dictationEngine: Voice.dictationEngine,
            uploads: uploads
        )
        model.isServerUnreachable = { [weak agentsList] in agentsList?.isOffline ?? false }
        return model
    }

    /// What the account panel's "Help & support" offers.
    private(set) var supportLinks: [LinkConfig] = []

    func loadSupportLinks() async {
        // The demo's deployment has no help of its own.
        guard !isDemo, supportLinks.isEmpty, let appearance = try? await client.send(API.getAppearance()) else { return }
        supportLinks = appearance.panelLinks
    }

    /// The current user and the Agents permission check.
    func bootstrap(accounts: AccountDirectory) async {
        async let user = try? client.send(API.getAuthenticatedUser())
        async let permissions = try? client.send(API.checkAuthorization(.createChat))
        async let experiments = try? client.send(API.getExperiments())
        if let experiments = await experiments {
            self.experiments = experiments
            if !isDemo {
                offersAutomations = experiments.contains(.chatAutomations)
                Self.remember(
                    offersAutomations, forKey: Self.offersAutomationsKey(account), account: account, accounts: accounts, defaults: defaults
                )
            }
        }
        areExperimentsSettled = true
        if let permissions = await permissions {
            canUseAgents = permissions[AuthorizationRequest.createChatKey] ?? false
            workspacesList.canUseAgents = canUseAgents ?? false
        }
        if let user = await user {
            // `WorkspaceActions.tsx:69`: the site role "owner".
            workspaceActions.isOwner = user.roles.contains { $0.name == "owner" }
            account.username = user.username
            account.name = user.name ?? ""
            account.avatarURL = user.avatarURL.flatMap { URL(string: $0) }
            // A sign-out or expiry during the bootstrap keeps its mark.
            if !isDemo {
                accounts.updateProfile(of: account.deployment, username: account.username, name: account.name, avatarURL: account.avatarURL)
            }
        }
        workspaceActions.resumePendingSequences()
        // The New workspace button needs the answer before the first visit of its tab.
        await workspaceTemplates.refresh()
    }

    static func createsWorkspacesKey(_ account: SavedAccount) -> String {
        "workspaces.canCreate.\(account.notificationScope)"
    }

    static func offersAutomationsKey(_ account: SavedAccount) -> String {
        "automations.offered.\(account.notificationScope)"
    }

    /// An answer can arrive after the sign-out, which has forgotten the last one.
    static func remember(_ answer: Bool, forKey key: String, account: SavedAccount, accounts: AccountDirectory, defaults: UserDefaults) {
        guard let saved = accounts.account(for: account.deployment),
              saved.userID == account.userID, !saved.signedOut else { return }
        defaults.set(answer, forKey: key)
    }

    /// Asks for background time so a restart or update can send its start
    /// step after the app leaves the foreground (docs/10 screen 21).
    static func beginBackgroundTask(_ name: String) -> @MainActor () -> Void {
        beginBackgroundTask(name) {}
    }

    /// The same, telling `onExpire` when the system takes the time back.
    static func beginBackgroundTask(_ name: String, onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let task = BackgroundTask()
        task.identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated {
                onExpire()
                task.end()
            }
        }
        return { task.end() }
    }
}

/// One `beginBackgroundTask` grant, ended once by whichever comes first:
/// the work finishing or the system's expiration handler.
@MainActor
private final class BackgroundTask {
    var identifier = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// The composition root's state: onboarding or a signed-in deployment, plus
/// the sheets that sit above either.
@MainActor
@Observable
final class AppModel {
    enum Phase {
        case launching
        /// The app ended twice right after it opened this account's deployment.
        case held(SavedAccount)
        case onboarding(OnboardingFlowModel)
        case signedIn(SignedInSession)
    }

    private(set) var phase: Phase = .launching {
        didSet {
            if case .onboarding(let left) = oldValue {
                if case .onboarding(let shown) = phase, shown === left {} else { left.leaveSignIn() }
            }
            let old: SignedInSession? = if case .signedIn(let session) = oldValue { session } else { nil }
            guard old !== currentSession else { return }
            old?.endChats()
            openCopies(accountSession)
            if accountSession == nil { startGuard?.stopTrial() }
            // The old deployment's watch stream must not outlive its session.
            if let old {
                old.fileTransfers.close()
                old.agentsList.stop()
                old.workspacesList.stop()
                old.stopNotifications()
                if let demo = old.demo {
                    demo.shutdown()
                    // However the demo is left: its exit, the account
                    // switcher or a deployment added from inside it.
                    purgeDemo(demo, account: old.account)
                }
            }
            // A launch keeps what the last run left, until the app is left again.
            if accountSession == nil || old != nil { quickActions?.refresh(self) }
        }
    }
    /// One per deployment for the app's lifetime: a session built again for
    /// the deployment sees the sequences the previous one still runs.
    @ObservationIgnored private var workspaceSequences: [DeploymentID: WorkspaceSequenceRegistry] = [:]
    /// One per sign-in, until it ends.
    @ObservationIgnored private var sessionStores: [DeploymentID: SessionDefaults] = [:]
    /// Account changes wait for a sign-out to finish; taps meanwhile are
    /// ignored.
    private(set) var isSigningOut = false
    /// "Add Deployment" from the switcher, shown as a sheet over the app.
    var addingDeployment: OnboardingFlowModel? {
        didSet { if oldValue !== addingDeployment { oldValue?.leaveSignIn() } }
    }
    /// Set when the refresh token was rejected (docs/03 section 2.7).
    var expiredAccount: SavedAccount?
    var revocationUnconfirmed = false
    var lockTurnedOff = false
    private(set) var removingAccounts: Set<DeploymentID> = []
    @ObservationIgnored private var pendingNotification: (ExternalRoute, String)?
    @ObservationIgnored private var tapTask: Task<Void, Never>?
    /// The app lock covers the app at launch and after backgrounding. It
    /// stays set through onboarding while another account is signed in, so
    /// leaving one account on the lock screen does not open the others.
    var isLocked = false {
        didSet {
            copies?.isAppLocked = isLocked
            if !isLocked, let (route, id) = pendingNotification {
                pendingNotification = nil
                openNotification(route, accountID: id)
            }
            if isLocked { endedShare = nil }
            if oldValue, !isLocked { openSharedChat() }
        }
    }
    private(set) var accounts: [SavedAccount] = []
    /// The accounts whose copies stay at the app start: signed in, with the setting on.
    var foldersToKeep: Set<String> { Set(auth.accounts.accounts.filter { !$0.signedOut && keepsChats($0) }.map { AccountData.copiesFolder($0) }) }
    /// Another app's share waits for a new chat page to take it.
    private(set) var hasShares = false
    /// The chat opened for a share that is for it.
    private(set) var sharedChat: ShareInbox.Target?
    /// A share for a chat whose sign-in has ended. It goes to no other account before the user says so.
    private(set) var endedShare: ShareInbox.Target?
    @ObservationIgnored private(set) var sharedChatTask: Task<Void, Never>?
    /// Whether the page that took the last share has files it did not send.
    /// They go when it closes, so the next share's chat waits.
    @ObservationIgnored private var hasUnsentFiles: @MainActor () -> Bool = { false }
    /// The lock covers an open page without removing it, so the page must
    /// not take a share, and upload its files, before the app is unlocked.
    var canTakeShares: Bool { hasShares && !isLocked }
    /// Set by a share until a shell has shown the new chat page for it. A page that was there may have taken it already.
    var opensShare = false
    var requireBiometry: Bool {
        didSet {
            defaults.set(requireBiometry, forKey: Self.requireBiometryKey)
            if self === Self.shared {
                AgentActivities.shared.lockChanged()
                if requireBiometry {
                    ShareSuggestions.forgetAll()
                    LocalNotifications.shared.removeReadable()
                }
                // An iPad can show the widget beside the app.
                QuickActions.shared.refresh(self)
            }
        }
    }

    let auth: AuthService
    @ObservationIgnored private(set) var copies: CopyAccess?
    let defaults: UserDefaults
    private let shareInbox: ShareInbox?
    private let quickActions: QuickActions?
    private let startGuard: StartGuard?
    @ObservationIgnored private var removesOldSignIns: Bool

    /// The app's one model, which App Intents reach too: Siri can run one
    /// before any window exists.
    static let shared = AppModel(
        auth: AuthService(store: KeychainSecureStore(), accounts: AccountDirectory()),
        prefill: LaunchArguments.deploymentURL ?? "",
        quickActions: .shared,
        startGuard: StartGuard(defaults: .standard),
        copies: { model in
            CopyAccess.live(keeping: { [weak model] in
                guard let model else { return nil }
                return model.foldersToKeep
            })
        },
        // Settings that were first read before the phone was unlocked can look empty.
        removesOldSignIns: UIApplication.shared.isProtectedDataAvailable
            && ProcessInfo.processInfo.environment["ActivePrewarm"] != "1"
    )
    private static let requireBiometryKey = "coder.device.requireBiometry"
    private static let log = Logger(subsystem: "com.coder.ios", category: "App")

    init(
        auth: AuthService, defaults: UserDefaults = .standard, prefill: String = "",
        shareInbox: ShareInbox? = Bundle.main.bundleIdentifier.flatMap(ShareInbox.init(appID:)),
        quickActions: QuickActions? = nil,
        startGuard: StartGuard? = nil,
        copies: ((AppModel) -> CopyAccess)? = nil,
        removesOldSignIns: Bool = false
    ) {
        self.auth = auth
        self.shareInbox = shareInbox
        self.quickActions = quickActions
        self.startGuard = startGuard
        self.removesOldSignIns = removesOldSignIns
        self.defaults = defaults
        requireBiometry = defaults.bool(forKey: Self.requireBiometryKey)
        self.copies = copies?(self)
        AccountData.removeLeftovers(accounts: auth.accounts.accounts, defaults: defaults)
        Notifier.removeStoredSummaries(defaults: defaults)
        AccountData.assignOldKeys(accounts: auth.accounts.accounts, current: auth.accounts.current, defaults: defaults)
        AccountData.removeSharedFiles()
        if defaults.bool(forKey: Self.demoOpenKey), let server = try? DemoServer(), let account = Self.demoAccount(server) {
            purgeDemo(server, account: account)
        }
        showLaunchPhase(prefill: prefill)
    }

    /// The first time the app is in front, which is before anyone can begin a sign-in. A cold start
    /// counts as in the background while the model is made.
    func cameToFront() {
        guard removesOldSignIns else { return }
        removesOldSignIns = false
        auth.removeUnlisted()
    }

    /// The saved current account behind the lock, else onboarding.
    private func showLaunchPhase(prefill: String) {
        reloadAccounts()
        if let current = auth.accounts.current, !current.signedOut, startGuard?.holds(current.deployment) == true {
            phase = .held(current)
            isLocked = requireBiometry
        } else if let current = auth.accounts.current, !current.signedOut, enter(current) {
            isLocked = requireBiometry
        } else {
            phase = .onboarding(makeOnboarding(
                startAtURL: !accounts.isEmpty, playsStart: accounts.isEmpty && prefill.isEmpty, prefill: prefill
            ))
            isLocked = requireBiometry && hasSignedInAccount
        }
        copies?.isAppLocked = isLocked
    }

    private var hasSignedInAccount: Bool { accounts.contains { !$0.signedOut } }

    // Leaving the app locks it on every page, also on onboarding: an account that is still signed in opens from there.
    func lockInBackground() { if requireBiometry, currentSession != nil || hasSignedInAccount { isLocked = true } }

    func turnOffLockWithoutPasscode() { requireBiometry = false; isLocked = false; lockTurnedOff = true }

    private func keepsChats(_ account: SavedAccount) -> Bool {
        !defaults.bool(forKey: AccountData.copiesOffKey(account))
    }

    private func openCopies(_ session: SignedInSession?) {
        let folder = session.flatMap { $0.keepsChats ? AccountData.copiesFolder($0.account) : nil }
        copies?.setAccount(folder, saveChats: { [weak session] in
            session?.chatStores.saveCopies() ?? []
        })
    }

    var currentSession: SignedInSession? {
        if case .signedIn(let session) = phase { return session }
        return nil
    }

    /// The signed-in deployment that notifications, intents and deep links
    /// act on. The demo is not one: nothing outside its screens reaches it.
    var accountSession: SignedInSession? {
        currentSession.flatMap { $0.isDemo ? nil : $0 }
    }

    /// `accountSession` until the server refuses it. The refused one stays on the screen, but
    /// nothing outside the app may show its chats.
    var sharedSession: SignedInSession? {
        accountSession.flatMap { auth.accounts.account(for: $0.account.deployment)?.signedOut == false ? $0 : nil }
    }

    func setKeepsChats(_ keeps: Bool) {
        guard let session = accountSession, session.keepsChats != keeps else { return }
        let folder = AccountData.copiesFolder(session.account)
        let key = AccountData.copiesOffKey(session.account)
        if keeps {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(true, forKey: key)
        }
        session.keepsChats = keeps
        if keeps {
            openCopies(session)
        } else {
            copies?.clear(folder)
            session.agentsList.forgetSavedChats()
        }
    }

    func notificationCredentials(_ account: SavedAccount) -> SessionCredentials? {
        guard !removingAccounts.contains(account.deployment),
              let saved = auth.accounts.account(for: account.deployment), !saved.signedOut, saved.userID == account.userID else { return nil }
        return auth.restore(account.deployment, onExpired: expiryHandler(account.deployment))
    }

    /// The account a notification was posted for.
    func notificationAccount(_ accountID: String) -> (SavedAccount, SessionCredentials)? {
        guard let account = auth.accounts.accounts.first(where: {
            NotificationSchedule(scope: $0.notificationScope, defaults: defaults).identifier == accountID
        }), let credentials = notificationCredentials(account) else { return nil }
        return (account, credentials)
    }

    @discardableResult
    func openNotification(_ route: ExternalRoute, accountID: String) -> Task<Void, Never>? {
        tapTask?.cancel()
        guard !isSigningOut, currentSession?.isDemo != true else { return nil }
        guard let (account, credentials) = notificationAccount(accountID) else { return nil }
        if requireBiometry && currentSession == nil {
            isLocked = true
            guard enter(account) else { return nil }
        }
        if isLocked {
            pendingNotification = (route, accountID)
            return nil
        }
        let client = auth.apiClient(for: credentials)
        let original = currentSession
        tapTask = Task {
            guard let user = try? await client.send(API.getAuthenticatedUser()), user.id == account.userID else { return }
            switch route {
            case .chat(let id, _):
                guard let chat = try? await client.send(API.getChat(chatID: id)), chat.id == id, chat.ownerID == user.id else { return }
            case .workspace(let id):
                guard let workspace = try? await client.send(API.getWorkspace(workspaceID: id)), workspace.id == id else { return }
            case .agents: break
            default: return
            }
            guard !Task.isCancelled, !isSigningOut, !isLocked, currentSession === original,
                  NotificationSchedule(scope: account.notificationScope, defaults: defaults).identifier == accountID,
                  notificationCredentials(account) === credentials else { return }
            if accountSession?.notificationID != accountID {
                guard let saved = auth.accounts.account(for: account.deployment), enter(saved) else { return }
            }
            guard accountSession?.notificationID == accountID else { return }
            open(route)
        }
        return tapTask
    }

    /// Takes the signed-in shell to a chat or the new chat page.
    func open(_ route: ExternalRoute) {
        accountSession?.externalRoute = route
    }

    /// A deep link from a notification or another app.
    func open(_ url: URL) {
        showStartAtRest()
        if let route = ExternalRoute(url: url) { open(route) }
        // The user just picked where to share, so nothing holds that back.
        if url.scheme == Bundle.main.bundleIdentifier { hasUnsentFiles = { false } }
        receiveShares()
        // Also when an earlier share still waits.
        if url.scheme == Bundle.main.bundleIdentifier { opensShare = hasShares }
    }

    // MARK: Shares

    /// Who comes with a link or a share, or from the demo, does not wait for the start page's animation.
    private func showStartAtRest() {
        if case .onboarding(let flow) = phase { flow.start.finish() }
    }

    /// Looks for what the share extension left. Its link opens the app, and
    /// a return to the app looks too, in case the link did not get through.
    func receiveShares() {
        let had = hasShares
        hasShares = shareInbox?.hasShares() == true
        if hasShares != had { opensShare = hasShares }
        if hasShares { showStartAtRest() }
        openSharedChat()
    }

    /// Opens the chat picked in the share sheet, on its account. A new chat
    /// takes the share when that chat cannot.
    private func openSharedChat() {
        guard !isLocked, !isSigningOut, currentSession?.isDemo != true, !hasUnsentFiles(),
              let target = shareInbox?.nextTarget() else { return }
        let saved = notificationAccount(target.accountID)
        // The share waits until the user opens the deployment.
        if let saved, startGuard?.isHeld(saved.0.deployment) == true { return }
        if requireBiometry, currentSession == nil, let saved, enter(saved.0) {
            // Unlocking comes back here.
            isLocked = true
            return
        }
        sharedChatTask?.cancel()
        sharedChatTask = Task {
            var isOpen = false
            if let (account, credentials) = saved,
               let chat = try? await auth.apiClient(for: credentials).send(API.getChat(chatID: target.chatID)) {
                isOpen = chat.ownerID == account.userID && !chat.archived
            }
            // A new chat may have taken a share during the lookup.
            guard !Task.isCancelled, !isLocked, !isSigningOut, currentSession?.isDemo != true, !hasUnsentFiles() else { return }
            let isOnAccount = accountSession?.notificationID == target.accountID
                || notificationAccount(target.accountID).map { enter($0.0) } == true
            if isOpen, isOnAccount {
                tapTask?.cancel()
                open(.chat(id: target.chatID, voiceMode: false))
                sharedChat = target
            } else {
                sharedChat = nil
                guard notificationAccount(target.accountID) != nil else {
                    // Without a session the question waits for the next one.
                    endedShare = sharedSession == nil ? nil : target
                    return
                }
                startNewChat(withShareFor: target)
            }
        }
    }

    /// Whether the open chat has a share to take.
    func hasShare(forChat chatID: String) -> Bool {
        !isLocked && sharedChat?.chatID == chatID && sharedChat?.accountID == accountSession?.notificationID
    }

    /// Adds the shares for the open chat to its composer, then goes on to the
    /// next chat with one.
    func takeShares(into composer: ComposerModel) {
        guard let sharedChat else { return }
        shareInbox?.take(for: sharedChat) { composer.addShared(text: $0.text, files: $0.files) }
        self.sharedChat = nil
        hasUnsentFiles = { [weak composer] in composer.map { $0.isEditingMessage || !$0.attachments.isEmpty } ?? false }
        openSharedChat()
    }

    /// Adds every waiting share to a new chat's draft.
    func takeShares(into model: NewChatModel) {
        shareInbox?.take { model.addShared(text: $0.text, files: $0.files) }
        hasUnsentFiles = { [weak model] in model?.attachments.isEmpty == false }
        hasShares = false
    }

    /// The user closed the page before it could take them.
    func discardShares() {
        guard hasShares else { return }
        shareInbox?.take { _ in }
        hasShares = false
        opensShare = false
    }

    private func startNewChat(withShareFor target: ShareInbox.Target) {
        shareInbox?.dropTarget(target)
        hasShares = shareInbox?.hasShares() == true
        opensShare = hasShares
    }

    func startNewChatWithEndedShare() {
        guard let target = endedShare else { return }
        endedShare = nil
        startNewChat(withShareFor: target)
    }

    func discardEndedShare() {
        guard let target = endedShare else { return }
        endedShare = nil
        shareInbox?.take(for: target) { _ in }
        openSharedChat()
    }

    // MARK: Demo

    /// Opens the built-in demo: the app as it is, over a deployment that
    /// lives in this process. Nothing is stored for it, so the next launch
    /// is the one there would have been without it.
    func enterDemo() {
        guard !isSigningOut, currentSession?.isDemo != true else { return }
        let server: DemoServer
        do {
            server = try DemoServer()
        } catch {
            Self.log.error("The demo could not start: \(String(describing: error), privacy: .public)")
            return
        }
        guard let account = Self.demoAccount(server) else { return }
        addingDeployment = nil
        expiredAccount = nil
        // A demo that ended with the app's process left without cleaning up.
        purgeDemo(server, account: account)
        defaults.set(true, forKey: Self.demoOpenKey)
        enter(SignedInSession(
            account: account, client: server.makeClient(), sequences: WorkspaceSequenceRegistry(store: .memory()), demo: server
        ))
    }

    /// Set while a demo is open, so that the next start cleans up after one that ended with the app.
    private static let demoOpenKey = "demo.open"

    private static func demoAccount(_ server: DemoServer) -> SavedAccount? {
        DeploymentID(baseURL: DemoServer.baseURL).map {
            SavedAccount(
                deployment: $0, userID: server.user.id, username: server.user.username, name: server.user.name ?? "",
                avatarURL: server.user.avatarURL.flatMap { URL(string: $0) }, lastUsedAt: .now, signedOut: false
            )
        }
    }

    /// Leaves the demo for what a launch shows.
    func exitDemo() {
        guard currentSession?.isDemo == true else { return }
        showLaunchPhase(prefill: "")
        showStartAtRest()
    }

    /// Removes what a demo session saved on the device: its attachment
    /// cache and preview storage, and the preferences its screens keyed by the demo's host or by
    /// one of its IDs (a chat's panel tab, a notification scope). Any demo
    /// server names them, so this also clears what an earlier one left.
    private func purgeDemo(_ server: DemoServer, account: SavedAccount) {
        AccountData.removeSession(account, defaults: defaults)
        // An empty marker would match every key.
        let markers = server.identifiers.filter { !$0.isEmpty }
        for key in UserDefaults.standard.dictionaryRepresentation().keys where markers.contains(where: key.contains) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Self.demoOpenKey)
    }

    // MARK: Account actions

    func select(_ account: SavedAccount) {
        guard !isSigningOut, account.signedOut || account.deployment != currentSession?.account.deployment else { return }
        startGuard?.release()
        if account.signedOut || !enter(account) {
            signInAgain(account)
        }
    }

    /// A deployment chosen on screen 02 that is still signed in opens as it
    /// does from the switcher, but behind the app lock. False when it has to
    /// sign in.
    func openSaved(_ deployment: DeploymentID) -> Bool {
        guard !isSigningOut, let account = auth.accounts.account(for: deployment), !account.signedOut else { return false }
        if deployment != currentSession?.account.deployment {
            let locks = requireBiometry && currentSession == nil
            startGuard?.release()
            guard enter(account) else { return false }
            if locks { isLocked = true }
        }
        addingDeployment = nil
        return true
    }

    func addDeployment() {
        guard !isSigningOut else { return }
        addingDeployment = makeOnboarding(startAtURL: true, prefill: "", onCancel: { [weak self] in
            self?.addingDeployment = nil
        })
    }

    /// Revokes the token, deletes it and returns to screen 02 (docs/10 screen 17).
    func signOut() async {
        guard !isSigningOut else { return }
        let account: SavedAccount
        switch phase {
        case .signedIn(let session) where session.isDemo:
            // The demo has no token to revoke and no stored item to delete.
            return exitDemo()
        case .signedIn(let session): account = session.account
        case .held(let held): account = held
        case .launching, .onboarding: return
        }
        isSigningOut = true
        currentSession?.endChats()
        startGuard?.release()
        removingAccounts.insert(account.deployment)
        stopWrites(account)
        forgetNotifications(account)
        defer {
            isSigningOut = false
            removingAccounts.remove(account.deployment)
        }
        // Before the first request, which can take long or never end.
        await copies?.end(AccountData.copiesFolder(account)).value
        let result = await auth.signOut(account.deployment)
        if case .failure(let error) = result {
            Self.log.error("Revocation not confirmed: \(String(describing: error), privacy: .public)")
            revocationUnconfirmed = true
        }
        purgeAccountData(account)
        reloadAccounts()
        expiredAccount = nil
        pendingNotification = nil
        phase = .onboarding(makeOnboarding(startAtURL: true, prefill: ""))
        isLocked = isLocked && hasSignedInAccount
    }

    /// Signs out of a saved deployment that is not current, then forgets it.
    func remove(_ account: SavedAccount) async {
        guard account.deployment != currentSession?.account.deployment, !isSigningOut else { return }
        guard removingAccounts.insert(account.deployment).inserted else { return }
        defer { removingAccounts.remove(account.deployment) }
        stopWrites(account)
        forgetNotifications(account)
        // Before the first request, which can take long or never end.
        await copies?.end(AccountData.copiesFolder(account)).value
        if !account.signedOut { await auth.signOut(account.deployment) }
        purgeAccountData(account)
        AccountData.removeSettings(account, defaults: defaults)
        auth.remove(account.deployment)
        reloadAccounts()
    }

    /// Back to the capability check for this deployment, which then offers
    /// sign-in on screen 03.
    func signInAgain(_ account: SavedAccount) {
        guard !isSigningOut else { return }
        expiredAccount = nil
        let model = makeOnboarding(startAtURL: true, prefill: account.deployment.rawValue)
        phase = .onboarding(model)
        Task { await model.urlModel.submit() }
    }

    func switchDeployment() {
        guard !isSigningOut else { return }
        expiredAccount = nil
        reloadAccounts()
        phase = .onboarding(makeOnboarding(startAtURL: true, prefill: ""))
    }

    // MARK: Internals

    /// Restores the stored session for `account`. False when none is stored.
    @discardableResult
    private func enter(_ account: SavedAccount) -> Bool {
        guard !removingAccounts.contains(account.deployment), startGuard?.isHeld(account.deployment) != true,
              let credentials = auth.restore(account.deployment, onExpired: expiryHandler(account.deployment)) else {
            return false
        }
        startGuard?.opening(account.deployment)
        var account = account
        account.lastUsedAt = .now
        auth.accounts.upsert(account)
        auth.accounts.setCurrent(account.deployment)
        enter(SignedInSession(
            account: account, client: auth.apiClient(for: credentials),
            sequences: workspaceSequences(for: account.deployment), accounts: auth.accounts,
            copies: copies?.store(AccountData.copiesFolder(account)), keepsChats: keepsChats(account), defaults: defaults,
            store: sessionStore(for: account.deployment)
        ))
        return true
    }

    private func workspaceSequences(for deployment: DeploymentID) -> WorkspaceSequenceRegistry {
        if let registry = workspaceSequences[deployment] { return registry }
        let registry = WorkspaceSequenceRegistry(store: sessionStore(for: deployment).pendingStarts(deployment))
        workspaceSequences[deployment] = registry
        return registry
    }

    private func sessionStore(for deployment: DeploymentID) -> SessionDefaults {
        if let store = sessionStores[deployment] { return store }
        let store = SessionDefaults(defaults)
        sessionStores[deployment] = store
        return store
    }

    /// Before the cleanup, so that nothing writes after it.
    private func stopWrites(_ account: SavedAccount) {
        sessionStores.removeValue(forKey: account.deployment)?.end()
        workspaceSequences[account.deployment] = nil
        BackgroundUploads.end(account.notificationScope)
    }

    @ObservationIgnored private var needsBootstrap = false

    private func enter(_ session: SignedInSession) {
        reloadAccounts()
        if !session.isDemo { AccountData.signedIn(session.account, defaults: defaults) }
        phase = .signedIn(session)
        needsBootstrap = true
        // A cold refresh must not bootstrap the visible account just to
        // check a different server. Its shell resumes this on first display.
        if UIApplication.shared.applicationState != .background || session.isDemo { bootstrapIfNeeded() }
    }

    func bootstrapIfNeeded() {
        guard needsBootstrap, let session = currentSession else { return }
        needsBootstrap = false
        Task { [auth] in
            await session.bootstrap(accounts: auth.accounts)
            reloadAccounts()
        }
    }

    private func makeOnboarding(
        startAtURL: Bool,
        playsStart: Bool = false,
        prefill: String,
        onCancel: (@MainActor () -> Void)? = nil
    ) -> OnboardingFlowModel {
        // Offered where Welcome shows: not in the Add Deployment sheet.
        var tryDemo: (@MainActor () -> Void)?
        if onCancel == nil { tryDemo = { [weak self] in self?.enterDemo() } }
        return OnboardingFlowModel(
            auth: auth,
            startAtURL: startAtURL,
            playsStart: playsStart,
            prefill: prefill,
            offersLock: !requireBiometry,
            onCancel: onCancel,
            onTryDemo: tryDemo,
            onForget: { [weak self] in
                guard let self else { return }
                forgetNotifications($0)
                copies?.end(AccountData.copiesFolder($0))
                purgeAccountData($0)
                AccountData.removeSettings($0, defaults: defaults)
            },
            onSessionEnded: { [weak self] in
                self?.copies?.end(AccountData.copiesFolder($0))
                self?.purgeAccountData($0)
            },
            onOpenSaved: { [weak self] in self?.openSaved($0) ?? false },
            onSessionExpired: { [weak self] deployment in await self?.sessionExpired(deployment) },
            onFinish: { [weak self] result, requireBiometry in
                self?.finishOnboarding(result, requireBiometry: requireBiometry)
            }
        )
    }

    func finishOnboarding(_ result: OnboardingResult, requireBiometry: Bool) {
        addingDeployment = nil
        // Signing in to one account must neither unlock the others nor turn the lock off.
        if requireBiometry, !isLocked { self.requireBiometry = true }
        startGuard?.release()
        startGuard?.opening(result.account.deployment)
        enter(SignedInSession(
            account: result.account, client: result.client,
            sequences: workspaceSequences(for: result.account.deployment), accounts: auth.accounts,
            copies: copies?.store(AccountData.copiesFolder(result.account)), keepsChats: keepsChats(result.account), defaults: defaults,
            store: sessionStore(for: result.account.deployment)
        ))
    }

    private func expiryHandler(_ deployment: DeploymentID) -> @Sendable () async -> Void {
        { [weak self] in await self?.sessionExpired(deployment) }
    }

    private func forgetNotifications(_ account: SavedAccount) {
        if accountSession?.account.notificationScope == account.notificationScope { accountSession?.stopNotifications() }
        LocalNotifications.shared.remove(account, defaults: defaults)
    }

    func sessionExpired(_ deployment: DeploymentID) {
        if let account = auth.accounts.accounts.first(where: { $0.deployment == deployment }) {
            forgetNotifications(account)
            purgeAccountData(account)
            copies?.end(AccountData.copiesFolder(account))
        }
        auth.accounts.markSignedOut(deployment)
        reloadAccounts()
        guard currentSession?.account.deployment == deployment else { return }
        currentSession?.endChats()
        currentSession?.fileTransfers.close()
        quickActions?.refresh(self)
        expiredAccount = accounts.first { $0.deployment == deployment }
    }

    private func purgeAccountData(_ account: SavedAccount) {
        stopWrites(account)
        startGuard?.forget(account.deployment)
        AccountData.removeSession(account, defaults: defaults)
        if !auth.accounts.accounts.contains(where: { !$0.signedOut && $0.deployment != account.deployment }) {
            AccountData.removeOldKeys(defaults: defaults)
        }
        if currentSession == nil || currentSession?.account.deployment == account.deployment { AccountData.removeSharedFiles() }
    }

    private func reloadAccounts() {
        accounts = auth.accounts.accounts
    }
}
