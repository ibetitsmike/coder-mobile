import AgentsFeature
import CoderAPI
import CoderAuth
import CoderDemo
import CoderModels
import ConversationFeature
import Foundation
import PanelFeature
import ProjectsFeature
import QueryCache
import SettingsFeature
import SkillsKit
import Testing
import WorkspacesFeature
@testable import CoderApp

/// The app's own HTTP path: the capability check, OAuth, token refresh,
/// revocation and every signed-in client that `AuthService` builds. The
/// demo must never use it.
private struct NoNetwork: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        Issue.record("The demo sent a request to the network: \(request.httpMethod ?? "") \(request.url?.path() ?? "")")
        throw URLError(.notConnectedToInternet)
    }
}

/// A Keychain stand-in that fails the test when anything touches it.
private struct UntouchedStore: SecureStore {
    func read(_ key: SecureStoreKey) throws -> Data? {
        Issue.record("The demo read the Keychain item \(key.account)")
        return nil
    }

    func write(_ data: Data, for key: SecureStoreKey) throws {
        Issue.record("The demo wrote the Keychain item \(key.account)")
    }

    func delete(_ key: SecureStoreKey) throws {
        Issue.record("The demo deleted the Keychain item \(key.account)")
    }

    func keys() throws -> [SecureStoreKey] {
        Issue.record("The demo listed the Keychain items")
        return []
    }
}

/// A Keychain stand-in that holds a real account's credentials.
final class MemoryStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SecureStoreKey: Data] = [:]

    func read(_ key: SecureStoreKey) throws -> Data? {
        lock.withLock { items[key] }
    }

    func write(_ data: Data, for key: SecureStoreKey) throws {
        lock.withLock { items[key] = data }
    }

    func delete(_ key: SecureStoreKey) throws {
        lock.withLock { items[key] = nil }
    }

    func keys() throws -> [SecureStoreKey] {
        lock.withLock { Array(items.keys) }
    }
}

/// The network of a real deployment, which no test reaches.
private struct Offline: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

/// What a real session saved on the device before a demo: the New chat
/// draft, which has one key for every deployment, and a chat's draft and
/// panel tab. `restore` puts back what the keys held before the test.
@MainActor
private struct RealPreferences {
    private let values = [
        "agents.empty-input": "A real draft",
        "agents.draft-input.3f0e5a52-1c57-4a0b-9a39-5d0c4f6f2b11": "A real reply, half written",
        "agents.last-active-tab.3f0e5a52-1c57-4a0b-9a39-5d0c4f6f2b11": "git",
    ]
    private let previous: [String: String?]

    init() {
        previous = values.reduce(into: [:]) { $0[$1.key] = UserDefaults.standard.string(forKey: $1.key) }
        for (key, value) in values { UserDefaults.standard.set(value, forKey: key) }
    }

    var areIntact: Bool {
        values.allSatisfy { UserDefaults.standard.string(forKey: $0.key) == $0.value }
    }

    func restore() {
        for (key, value) in previous { UserDefaults.standard.set(value, forKey: key) }
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct DemoModeTests {
    /// Waits for state the app reaches on its own tasks.
    private func eventually(_ what: String, _ condition: @MainActor () -> Bool) async {
        for _ in 0..<3000 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(), "Timed out waiting for \(what)")
    }

    private func makeApp(_ defaults: UserDefaults) -> AppModel {
        let auth = AuthService(store: UntouchedStore(), accounts: AccountDirectory(defaults: defaults), transport: NoNetwork())
        return AppModel(auth: auth, defaults: defaults)
    }

    private func isOnboarding(_ app: AppModel) -> Bool {
        if case .onboarding = app.phase { true } else { false }
    }

    @Test func theStartPagePlaysEachTimeItComesUp() throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func isAtRest(_ app: AppModel) -> Bool? {
            if case .onboarding(let flow) = app.phase { flow.start.isResting } else { nil }
        }
        let app = makeApp(defaults)
        #expect(isAtRest(app) == false)
        app.open(try #require(URL(string: "com.coder.ios://share")))
        #expect(isAtRest(app) == true)

        let other = makeApp(defaults)
        #expect(isAtRest(other) == false)
        other.enterDemo()
        other.exitDemo()
        #expect(isAtRest(other) == false)

        // Someone with an account finds it beside the address form.
        let address = try #require(URL(string: "https://coder.example.com"))
        let saved = SavedAccount(
            deployment: try #require(DeploymentID(baseURL: address)), userID: "u", username: "ada", name: "Ada",
            avatarURL: nil, lastUsedAt: .now, signedOut: true
        )
        let accounts = AccountDirectory(defaults: defaults)
        accounts.upsert(saved)
        let known = AppModel(auth: AuthService(store: MemoryStore(), accounts: accounts, transport: Offline()), defaults: defaults)
        #expect(isAtRest(known) == false)
        known.signInAgain(saved)
        #expect(isAtRest(known) == false)
        known.switchDeployment()
        #expect(isAtRest(known) == false)
    }

    @Test func theDemoKnowsAtTheStartThatItCreatesWorkspaces() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = makeApp(defaults)
        guard case .onboarding(let welcome) = app.phase else {
            Issue.record("A fresh install starts at onboarding")
            return
        }
        let tryDemo = try #require(welcome.onTryDemo)
        tryDemo()
        let session = try #require(app.currentSession)
        for _ in 0..<500 where !session.workspaceTemplates.canCreate {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.workspaceTemplates.canCreate)
    }

    @Test func aDemoSessionRunsTheAppInProcessAndLeavesNothingBehind() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = makeApp(defaults)
        #expect(isOnboarding(app))

        // Enter as the start page's "Try a demo" does: the session is built on
        // the in-process deployment.
        guard case .onboarding(let welcome) = app.phase else {
            Issue.record("A fresh install starts at onboarding")
            return
        }
        let tryDemo = try #require(welcome.onTryDemo)
        tryDemo()
        let session = try #require(app.currentSession)
        let server = try #require(session.demo)
        #expect(session.client.transport as? DemoServer === server)
        #expect(session.client.baseURL == DemoServer.baseURL)
        // Where a deployment's host shows, the demo shows its name.
        #expect(session.account.deployment == .demo)
        #expect(session.account.deployment.displayHost == "Coder Demo")
        #expect(app.accountSession == nil)

        // Bootstrap: the user and the Agents permission.
        await eventually("the bootstrap") { session.canUseAgents != nil && session.areExperimentsSettled }
        #expect(session.canUseAgents == true)
        #expect(session.account.username == "demo")
        #expect(session.account.name == "Demo User")

        // The chat list, with the watch connected.
        session.agentsList.start()
        await eventually("the chat list") { session.agentsList.chats?.count == 5 && session.agentsList.isWatchConnected == true }
        let chat = try #require(session.agentsList.chats?.first)
        #expect(chat.title == "Add rate limiting to the checkout API")

        // Open the chat: its history loads and its stream opens.
        let screens = ChatScreenStore(session: session)
        let models = screens.models(for: chat.id, isOnPath: true)
        await eventually("the conversation") {
            models.conversation.store?.messages.count == 16 && models.conversation.store?.chatStatus == .waiting
        }
        let store = try #require(models.conversation.store)
        let before = store.messages.count
        // What the conversation's views keep running while they show.
        let page = Task {
            async let catalog: Void = models.composer.observeModels()
            async let setup: Void = models.composer.setup.observe()
            _ = await (catalog, setup)
        }
        defer { page.cancel() }

        // Send: the scripted turn streams in and ends with the whole reply.
        models.composer.text = "Does this cover retries from one customer on two devices?"
        await eventually("the composer") { models.composer.canSend }
        await models.composer.send()
        await eventually("the turn to start") { store.chatStatus == .running }
        await eventually("the reply") { store.chatStatus == .waiting && store.messages.count == before + 4 }
        let turn = store.messages.suffix(4)
        #expect(turn.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(turn.first?.content == [.text(ChatTextPart(text: "Does this cover retries from one customer on two devices?"))])
        let answer = (turn.last?.content ?? []).compactMap { part -> String? in
            if case .text(let text) = part { text.text } else { nil }
        }.joined()
        #expect(answer.hasPrefix("Here is where the branch stands."))
        #expect(answer.hasSuffix("Say the word and I will run them and commit the result."))
        #expect(store.state.streamState == nil)
        #expect(store.state.shownError == nil)

        // The chat watch brought the turn's summary to the list row.
        await eventually("the list row") {
            session.agentsList.chats?.first { $0.id == chat.id }?.lastTurnSummary != chat.lastTurnSummary
        }

        // Nothing outside the app's screens acts on the demo.
        app.open(.chat(id: chat.id, voiceMode: false))
        app.open(try #require(URL(string: "coder-ios://chat/\(chat.id)")))
        #expect(session.externalRoute == nil)
        await session.refreshNotifications()
        let refresh = NotificationRefresh(
            defaults: defaults, authorized: { true },
            post: { _, _ in Issue.record("The demo was considered for refresh and posted an alert") },
            isShown: { _, _ in false }, withdraw: { _, _ in }
        )
        #expect(await refresh.next(in: app) == nil)
        #expect(await refresh.run(in: app))
        session.syncInboxWatch()
        #expect(session.inboxWatch == nil)

        // Exit: back to the first-run screen, with nothing saved.
        screens.retain(only: [])
        app.exitDemo()
        #expect(app.currentSession == nil)
        #expect(isOnboarding(app))
        #expect(app.accounts.isEmpty)
        #expect(app.auth.accounts.current == nil)

        // The next launch has no demo to restore.
        let relaunched = makeApp(defaults)
        #expect(relaunched.currentSession == nil)
        #expect(isOnboarding(relaunched))
    }

    /// Every tab and screen, driven as its views drive it. The demo must
    /// serve each request: a route it lacks would show as an error state.
    @Test func everyScreenOfTheDemoIsServedInProcess() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = makeApp(defaults)
        app.enterDemo()
        let session = try #require(app.currentSession)
        let server = try #require(session.demo)
        await eventually("the bootstrap") { session.canUseAgents != nil && session.areExperimentsSettled }
        var running: [Task<Void, Never>] = []
        defer { running.forEach { $0.cancel() } }

        // Agents: the list, the usage ring, search, the archive.
        let list = session.agentsList
        list.start()
        await eventually("the chat list") { list.chats?.count == 5 && list.isWatchConnected == true }
        running.append(Task { await session.usageIndicator.observe(username: session.account.username) })
        await eventually("the usage ring") { session.usageIndicator.sections.count == 2 }
        let search = ChatSearchModel(list: list)
        search.setText("flaky cart")
        search.submit()
        await eventually("the search") { search.results?.map(\.title) == ["Fix the flaky cart total test"] }
        #expect(search.error == nil)
        list.setArchived(true)
        await eventually("the archive") { list.chats?.map(\.title) == ["Spike: try the new image pipeline"] }
        list.setArchived(false)
        await eventually("the chat list again") { list.chats?.count == 5 }
        #expect(list.listState.error == nil)

        // A chat's menu: rename with a proposed title, pin, unread, archive.
        let flaky = try #require(list.chats?.first { $0.title == "Fix the flaky cart total test" })
        session.chatActions.startRename(flaky)
        let rename = try #require(session.chatActions.renaming)
        rename.generate()
        await eventually("the proposed title") { !rename.isGenerating }
        #expect(rename.generateError == nil)
        rename.userEdited("Fix the cart total test")
        #expect(await rename.save())
        await eventually("the new title") { list.chats?.contains { $0.title == "Fix the cart total test" } == true }
        session.chatActions.setPinned(flaky, true)
        await eventually("the pin") { list.chats?.first { $0.id == flaky.id }?.pinOrder == 1 }
        session.chatActions.setRead(flaky, true)
        await eventually("the read mark") { list.chats?.first { $0.id == flaky.id }?.hasUnread == false }
        let release = try #require(list.chats?.first { $0.title == "Draft release notes for 4.2" })
        session.chatActions.archive(release)
        await eventually("the archived chat to leave") { list.chats?.contains { $0.id == release.id } == false }
        #expect(session.chatActions.toast == nil)

        // Projects: the list, a project's page, a new project.
        session.projectsList.start()
        await eventually("the projects") { session.projectsList.projects?.map(\.name) == ["Storefront", "Mobile app", "Design system"] }
        let storefront = try #require(session.projectsList.projects?.first)
        let project = ProjectPageModel(
            projectID: storefront.id, cache: session.cache, service: session.projectsService, currentUserID: session.account.userID
        )
        project.start()
        await eventually("the project's page") {
            project.chats?.count == 2 && project.instructions?.instructions.isEmpty == false && project.skills?.state == .loaded
        }
        #expect(project.chatsState.error == nil && project.instructionsState.error == nil)
        if let chat = project.chats?.first, project.showsCost {
            running.append(Task { await project.observeCost(of: chat) })
        }
        let form = session.projectsList.makeCreateForm()
        form.name = "Docs"
        let created = await form.submit()
        #expect(created?.name == "Docs")
        #expect(form.error == nil)
        session.icons.load(storefront.icon)
        await eventually("the project's icon") { session.icons.image(for: storefront.icon) != nil }

        // A chat: the panel's summary, git and workspace, then the history tools.
        let screens = ChatScreenStore(session: session)
        let chat = try #require(list.chats?.first { $0.title == "Add rate limiting to the checkout API" })
        let models = screens.models(for: chat.id, isOnPath: true)
        await eventually("the conversation") { models.conversation.store?.chatStatus == .waiting }
        let composer = models.composer, panel = models.panel
        running.append(Task {
            async let catalog: Void = composer.observeModels()
            async let setup: Void = composer.setup.observe()
            async let servers: Void = composer.observeMCPServers()
            async let workspaces: Void = composer.observeWorkspaceOptions()
            async let keyboard: Void = composer.observeKeyboardQueries()
            async let history: Void = composer.observePromptHistory()
            async let entitlements: Void = panel.summary.observeEntitlements()
            async let cost: Void = panel.summary.observeCost()
            async let diff: Void = panel.git.observeRemoteDiff()
            async let ports: Void = panel.runPorts()
            _ = await (catalog, setup, servers, workspaces, keyboard, history, entitlements, cost, diff, ports)
        })
        session.chatActions.checkShareAuthorization(organizationIDs: [chat.organizationID])
        await eventually("the panel's workspace") {
            panel.workspace.workspace?.name == "storefront-api" && panel.workspace.regions.count == 1
        }
        await eventually("the panel's git view") {
            if case .files(let files, _) = panel.git.content { !files.isEmpty } else { false }
        }
        await eventually("the chat's cost") {
            if case .value = panel.summary.cost { true } else { false }
        }
        #expect(panel.tabs == [.summary, .git])
        #expect(!panel.hasTerminal)
        await models.panelAttachments.model.loadEarlier()
        #expect(!models.panelAttachments.model.earlierFailed)

        // Send, interrupt, then send again and let the turn end.
        let store = try #require(models.conversation.store)
        composer.text = "Check the branch"
        await eventually("the composer") { composer.canSend }
        await composer.send()
        await eventually("the turn to start") { store.chatStatus == .running }
        await composer.interrupt()
        await eventually("the interrupt") { store.chatStatus == .waiting }
        composer.text = "Go on"
        await eventually("the composer again") { composer.canSend }
        await composer.send()
        await eventually("the second turn") { store.chatStatus == .running }
        await eventually("the reply") { store.chatStatus == .waiting && store.messages.last?.role == .assistant }
        #expect(store.state.shownError == nil)

        // A new chat: the page's lists, then the first message and its reply.
        let newChat = NewChatModel(
            service: .live(client: session.client), cache: session.cache, storage: session.drafts, currentUserID: session.account.userID
        )
        running.append(Task {
            async let page: Void = newChat.load()
            async let setup: Void = newChat.setup.observe()
            _ = await (page, setup)
        })
        await eventually("the new chat page") { newChat.effectiveOrganization != nil && newChat.workspaces?.count == 5 }
        running.append(Task { await newChat.loadOrganization() })
        newChat.text = "Add a health check endpoint"
        await eventually("the new chat composer") { newChat.canSend }
        #expect(newChat.modelsError == nil && newChat.workspacesError == nil && newChat.projectsError == nil)
        #expect(newChat.permissionsError == nil && newChat.overridesError == nil && newChat.mcpServersError == nil)
        let started = try #require(await newChat.send())
        #expect(newChat.createError == nil)
        #expect(started.title == "Add a health check endpoint")
        await eventually("the new chat in the list") { list.chats?.first?.id == started.id }
        let startedModels = screens.models(for: started.id, isOnPath: true)
        await eventually("the new chat's reply") {
            startedModels.conversation.store?.chatStatus == .waiting && startedModels.conversation.store?.messages.last?.role == .assistant
        }

        // Workspaces: the list, a workspace's page, a stop and a start.
        let workspaces = session.workspacesList
        workspaces.start()
        await eventually("the workspaces") { workspaces.workspaces?.count == 5 }
        #expect(workspaces.listState.error == nil)
        let detail = WorkspaceDetailModel(
            ownerName: "demo", workspaceName: "storefront-api", actions: session.workspaceActions,
            service: session.workspacesService, canUseAgents: true, portPreferences: session.portPreferences
        )
        detail.start()
        await eventually("the workspace's page") {
            detail.workspace != nil && detail.template != nil && detail.permissions != nil && !detail.regions.isEmpty
                && detail.ports.values.contains { !$0.isEmpty }
        }
        #expect(detail.state.error == nil)
        // The panel and the page share the session's one `/regions` request;
        // one region offers no choice and checks no latency.
        #expect(session.proxies.regionsRequests == 1)
        #expect(!session.proxies.offersChoice)
        #expect(session.proxies.latencies.isEmpty)
        #expect(session.proxies.choice == nil)
        let workspace = try #require(detail.workspace)
        detail.showBuildLog()
        await eventually("the build log") { !detail.buildLog.logs.isEmpty }
        #expect(!detail.buildLog.failed)
        session.workspaceActions.toggleFavorite(workspace)
        await eventually("the favorite") { detail.workspace?.favorite == true }
        session.workspaceActions.perform(.stop, on: workspace, surface: .detail)
        if let confirmation = session.workspaceActions.confirmation { session.workspaceActions.confirm(confirmation) }
        await eventually("the stop") { detail.workspace?.latestBuild.status == .stopped }
        let stopped = try #require(detail.workspace)
        session.workspaceActions.perform(.start, on: stopped, surface: .detail)
        if let confirmation = session.workspaceActions.confirmation { session.workspaceActions.confirm(confirmation) }
        await eventually("the start") { detail.workspace?.latestBuild.status == .running }
        #expect(session.workspaceActions.toast == nil)
        #expect(detail.buildError == nil)

        // Settings: each section a member has.
        let settings = session.agentSettings
        settings.start()
        await eventually("the settings sections") { settings.sections == [.general, .agents, .skills, .mcpConnections, .compaction] }
        let service = AgentSettingsService.live(client: session.client)
        let general = GeneralSettingsModel(cache: settings.cache, service: service)
        general.start()
        let overrides = ModelOverridesModel(cache: settings.cache, service: service)
        overrides.start()
        let compaction = CompactionSettingsModel(cache: settings.cache, service: service)
        compaction.start()
        compaction.syncOrganizationQueries()
        let connections = MCPConnectionsModel(cache: settings.cache, service: service)
        connections.start()
        let skills = SkillsListModel(kind: .personal, scope: settings.personalSkills, canEdit: true)
        await skills.load()
        let organizationSkills = OrganizationSkillsModel(cache: settings.cache, service: service)
        organizationSkills.start()
        await eventually("the general settings") { general.saved != nil }
        await eventually("the model overrides") { overrides.overrides != nil }
        await eventually("the compaction settings") { !compaction.enabledModels.isEmpty }
        await eventually("the MCP connections") { connections.servers != nil }
        // The demo's organization has no skill of its own: it shows the empty list.
        await eventually("the skills") {
            skills.state == .loaded && organizationSkills.selectedOrganization.flatMap {
                settings.cache.data(.organizationSkills(organizationID: $0.id), as: [SkillMetadata].self)
            } == []
        }
        #expect(general.preferencesError == nil && overrides.overridesError == nil && overrides.modelsError == nil)
        #expect(compaction.thresholdsError == nil && connections.error == nil)
        #expect(organizationSkills.skillsError == nil && organizationSkills.preferencesError == nil)
        #expect(skills.skills.map(\.name) == ["release-notes"])
        general.setThinkingDisplay(.alwaysExpanded)
        await eventually("the saved preference") { general.saved?.thinkingDisplayMode == .alwaysExpanded && general.saving.isEmpty }
        #expect(general.toast == nil)

        // Not one request left the process or went unanswered.
        #expect(server.unservedRoutes == [])
        // Leaving removes what the screens saved under the demo's IDs.
        let saved = "demo-mode-tests.draft.\(started.id)"
        UserDefaults.standard.set("half a thought", forKey: saved)
        screens.retain(only: [])
        app.exitDemo()
        #expect(isOnboarding(app))
        #expect(UserDefaults.standard.object(forKey: saved) == nil)
        #expect(UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.contains(session.account.userID) } == false)
    }

    @Test func aRealDraftSurvivesADemoThatTypedInNewChat() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let real = RealPreferences()
        defer { real.restore() }
        let app = makeApp(defaults)
        app.enterDemo()
        let session = try #require(app.currentSession)

        // The demo's New chat page starts empty and keeps its own draft.
        let page = session.makeNewChat()
        #expect(page.text.isEmpty)
        page.text = "Typed in the demo"
        #expect(session.makeNewChat().text == "Typed in the demo")
        #expect(real.areIntact)

        app.exitDemo()
        #expect(isOnboarding(app))
        #expect(real.areIntact)
        // The next demo does not inherit the last one's draft.
        app.enterDemo()
        #expect(app.currentSession?.makeNewChat().text.isEmpty == true)
        app.exitDemo()
        #expect(real.areIntact)
    }

    @Test func leavingThroughTheAccountSwitcherClearsWhatTheDemoSaved() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // A saved account whose credentials restore, so the switcher can enter it.
        let address = try #require(URL(string: "https://coder.example.test"))
        let deployment = try #require(DeploymentID(baseURL: address))
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: Offline())
        let endpoint = deployment.baseURL.appending(path: "oauth2")
        try auth.vault.setRegistration(ClientRegistration(
            clientID: "client", registrationAccessToken: "registration", registrationClientURI: endpoint, redirectURI: "coder-ios://oauth",
            endpoints: OAuth2Endpoints(issuer: deployment.baseURL, authorization: endpoint, token: endpoint, revocation: nil, registration: nil)
        ), for: deployment)
        try auth.vault.setTokens(TokenSet(accessToken: "token", refreshToken: nil, expiresAt: nil, scope: nil), for: deployment)
        let account = SavedAccount(
            deployment: deployment, userID: "7b0e4f0a-6f0a-4c56-8f0e-2a4d1f6f9c33", username: "sam", name: "Sam", avatarURL: nil,
            lastUsedAt: .now, signedOut: false
        )
        auth.accounts.upsert(account)
        let real = RealPreferences()
        defer {
            real.restore()
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains("coder.example.test") || key.contains(account.userID) {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let app = AppModel(auth: auth, defaults: defaults)
        #expect(isOnboarding(app))

        // In the demo, a fixture chat and a chat made there each save a panel tab.
        app.enterDemo()
        let session = try #require(app.currentSession)
        session.agentsList.start()
        await eventually("the chat list") { session.agentsList.chats?.isEmpty == false }
        let chat = try #require(session.agentsList.chats?.first)
        let made = try await session.client.send(API.createChat(request: CreateChatRequest(organizationID: chat.organizationID, content: [])))
        let screens = ChatScreenStore(session: session)
        let saved = [chat.id, made.id].map { "agents.last-active-tab.\($0)" }
        for id in [chat.id, made.id] {
            screens.models(for: id, isOnPath: true).panel.tab = .git
        }
        #expect(saved.allSatisfy { UserDefaults.standard.string(forKey: $0) == "git" })
        screens.retain(only: [])

        app.select(account)
        #expect(app.currentSession?.isDemo == false)
        #expect(app.currentSession?.account.deployment == deployment)
        #expect(saved.allSatisfy { UserDefaults.standard.object(forKey: $0) == nil })
        #expect(real.areIntact)

        // A demo that ended with the app's process cleaned nothing. The
        // next one does, before it shows.
        for key in saved { UserDefaults.standard.set("git", forKey: key) }
        app.enterDemo()
        #expect(app.currentSession?.isDemo == true)
        #expect(saved.allSatisfy { UserDefaults.standard.object(forKey: $0) == nil })
        #expect(real.areIntact)

        // So does the next start of the app.
        for key in saved { UserDefaults.standard.set("git", forKey: key) }
        _ = AppModel(auth: auth, defaults: defaults)
        #expect(saved.allSatisfy { UserDefaults.standard.object(forKey: $0) == nil })
        #expect(real.areIntact)
        app.exitDemo()
        await app.signOut()
    }

    @Test func signOutLeavesTheDemoWithoutRevokingAnything() async throws {
        let suite = "demo-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = makeApp(defaults)
        app.enterDemo()
        #expect(app.currentSession?.isDemo == true)
        await app.signOut()
        #expect(app.currentSession == nil)
        #expect(!app.revocationUnconfirmed)
        #expect(app.accounts.isEmpty)
    }

    @Test func linksToTheDemoHostOpenNothing() throws {
        #expect(!DemoLinks.opens(DemoServer.baseURL.appending(path: "templates")))
        #expect(!DemoLinks.opens(try #require(URL(string: "https://demo.coder.invalid/demo/storefront-api/pull/128"))))
        #expect(DemoLinks.opens(try #require(URL(string: "https://coder.com/docs"))))
    }

    /// Intents read the app's shared model, so this one drives it: the
    /// running app shows the demo while the test asks as Siri would.
    @Test func intentsTreatTheDemoAsSignedOut() async throws {
        let app = AppModel.shared
        try #require(app.currentSession == nil, "The test host must start signed out")
        app.enterDemo()
        defer { app.exitDemo() }
        #expect(app.currentSession?.isDemo == true)
        #expect(throws: CoderIntentError.self) { try SignedInSession.forIntent() }
        #expect(AppModel.shared.openNotification(.agents, accountID: "demo") == nil)
        #expect(app.currentSession?.externalRoute == nil)
    }
}
