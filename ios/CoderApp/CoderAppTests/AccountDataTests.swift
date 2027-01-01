import AgentsFeature
import CoderAuth
import CoderModels
import Foundation
import OnboardingFeature
import PanelFeature
import PortsFeature
import Testing
import WebKit
@testable import CoderApp
@testable import ConversationFeature

/// What is on the phone after each way a session can end (DECISIONS P124).
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AccountDataTests {
    private func session(_ account: SavedAccount) -> Set<String> {
        let scope = account.notificationScope, deployment = account.deployment.rawValue
        return [
            "agents.running-uploads.\(scope)", "workspaces.canCreate.\(scope)", "automations.offered.\(scope)",
            "automation.draft.\(scope)", "workspaces.pendingSequences.\(deployment)", "user-selected-proxy.\(deployment)",
            "\(scope).coder.recent-models.\(account.userID)", "\(scope).agents.draft-input.chat", "\(scope).agents.empty-input",
            "\(scope).agents.selected-organization-id", "\(scope).listening-ports-protocol-workspace-workspace",
            "\(scope).agents.project-scope", "\(scope).agents.recent-project-ids", "\(scope).agents.right-panel-tabs.chat",
            "notifications.\(scope).enabled", "notifications.\(scope).attempt", "notifications.\(scope).retry",
            "notifications.\(scope).identifier", "notifications.\(scope).pushWindow", "notifications.\(scope).memory",
        ]
    }

    private func settings(_ account: SavedAccount) -> Set<String> {
        let scope = account.notificationScope
        return Set(["interval", "questions", "finishedTurns", "buildFailures", "completionSound", "workingChats"].map {
            "notifications.\(scope).\($0)"
        } + ["\(scope).agents.diff-view-style", AccountData.copiesOffKey(account)])
    }

    private func fill(_ accounts: [SavedAccount], _ defaults: UserDefaults) {
        for account in accounts {
            for key in session(account).union(settings(account)) { defaults.set("left", forKey: key) }
        }
    }

    private func left(_ h: RefreshHarness, of accounts: SavedAccount...) -> Set<String> {
        Set(accounts.flatMap { session($0).union(settings($0)) }.filter { h.defaults.object(forKey: $0) != nil })
    }

    private func registration(_ h: RefreshHarness, _ account: SavedAccount) throws -> ClientRegistration? {
        try h.app.auth.vault.registration(for: account.deployment)
    }

    /// Two accounts of two users, the first one open.
    private func twoAccounts() async throws -> (RefreshHarness, AppModel, SavedAccount, SavedAccount) {
        let h = try await RefreshHarness()
        let one = try h.add("one.test", .init())
        var two = try h.add("two.test", .init())
        two.userID = "another-user"
        h.app.auth.accounts.upsert(two)
        h.app.auth.accounts.setCurrent(one.deployment)
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        try #require(app.accountSession?.account.deployment == one.deployment)
        fill([one, two], h.defaults)
        return (h, app, one, two)
    }

    @Test func signOutKeepsTheSettingsAndTheOtherAccount() async throws {
        let (h, app, one, two) = try await twoAccounts()
        await app.signOut()
        #expect(left(h, of: one, two) == settings(one).union(session(two)).union(settings(two)))
        #expect(try registration(h, one) != nil)
    }

    @Test func aRefusedSessionDeletesTheSame() async throws {
        let (h, app, one, two) = try await twoAccounts()
        let credentials = try #require(app.notificationCredentials(one))
        _ = try? await credentials.refresh()
        #expect(app.expiredAccount?.deployment == one.deployment)
        #expect(left(h, of: one, two) == settings(one).union(session(two)).union(settings(two)))
        #expect(try registration(h, one) != nil)
    }

    @Test func anAccountThatIsNotOpenLosesTheSameWhenItsSessionIsRefused() async throws {
        let (h, app, one, two) = try await twoAccounts()
        let credentials = try #require(app.notificationCredentials(two))
        _ = try? await credentials.refresh()
        #expect(left(h, of: one, two) == settings(two).union(session(one)).union(settings(one)))
        #expect(app.accountSession?.store.isEnded == false)
    }

    @Test func removingADeploymentLeavesNothingOfIt() async throws {
        let (h, app, one, two) = try await twoAccounts()
        await app.remove(two)
        #expect(left(h, of: one, two) == session(one).union(settings(one)))
        #expect(try registration(h, two) == nil)
        #expect(try registration(h, one) != nil)
        let named = h.defaults.dictionaryRepresentation().keys.filter { $0.contains("two.test") || $0.contains(two.userID) }
        #expect(named.isEmpty)
    }

    @Test func nothingIsWrittenAfterTheEnd() async throws {
        let (h, app, one, two) = try await twoAccounts()
        let open = try #require(app.accountSession)
        let server = Region(
            id: "region", name: "region", displayName: "Region", healthy: true, pathAppURL: "https://one.test", wildcardHostname: ""
        )
        open.drafts.write("before", "left")
        #expect(h.defaults.string(forKey: "\(one.notificationScope).before") == "left")
        await app.signOut()
        let after = left(h, of: one, two)
        open.drafts.write(RecentModels.key(userID: one.userID), "left")
        open.panelPreferences.write("agents.right-panel-tabs.chat", "left")
        _ = open.proxies.select(server)
        open.agentsList.selectScope("project", label: "left")
        open.portPreferences.set(.https, workspaceID: "workspace")
        #expect(left(h, of: one, two) == after)
        #expect(h.defaults.object(forKey: "\(one.notificationScope).agents.project-scope") == nil)
        #expect(h.defaults.object(forKey: ProxyChoiceStore.key(deployment: one.deployment.rawValue)) == nil)
        #expect(after.isSuperset(of: session(two)))
    }

    @Test(arguments: ["current", "other", "behind the lock"])
    func aTypedAddressThatIsSignedInOpensIt(from place: String) async throws {
        let (h, app, one, two) = try await twoAccounts()
        let open = try #require(app.accountSession)
        let wanted = place == "other" ? two : one
        let flow: OnboardingFlowModel
        if place == "behind the lock" {
            app.requireBiometry = true
            app.switchDeployment()
            guard case .onboarding(let shown) = app.phase else { Issue.record("no sign-in page"); return }
            flow = shown
        } else {
            app.addDeployment()
            flow = try #require(app.addingDeployment)
        }
        flow.urlModel.input = wanted.deployment.baseURL.absoluteString + "/"
        await flow.urlModel.submit()

        #expect(app.accountSession?.account.deployment == wanted.deployment && app.addingDeployment == nil)
        #expect((app.accountSession === open) == (place == "current") && app.isLocked == (place == "behind the lock"))
        #expect(left(h, of: one, two) == session(one).union(settings(one)).union(session(two)).union(settings(two)))
        let paths = await h.server.requests.compactMap { $0.url?.path() }
        #expect(!paths.contains { $0.contains("buildinfo") || $0.contains("oauth") })
    }

    @Test func aRefusedSessionSignsInAgainInsteadOfOpening() async throws {
        let (_, app, one, _) = try await twoAccounts()
        app.addDeployment()
        let typed = try #require(app.addingDeployment).urlModel
        typed.input = one.deployment.rawValue
        await typed.submit()
        _ = try? await #require(app.notificationCredentials(one)).refresh()
        let expired = try #require(app.expiredAccount)
        app.signInAgain(expired)
        guard case .onboarding(let flow) = app.phase else { Issue.record("no sign-in page"); return }
        for _ in 0..<200 where flow.urlModel.phase == .editing || flow.urlModel.phase == .checking { try await Task.sleep(for: .milliseconds(10)) }
        // The check ran: this server does not answer it.
        guard case .failed = flow.urlModel.phase else { Issue.record("no check"); return }
        await flow.urlModel.submit()
        #expect(app.currentSession == nil && app.expiredAccount == nil)
    }

    @Test(arguments: [true, false])
    func closingTheSignInPageEndsASignInThatRuns(inSheet: Bool) async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        try h.app.auth.vault.setTokens(nil, for: account.deployment)
        h.app.auth.accounts.markSignedOut(account.deployment)
        let flow: OnboardingFlowModel
        if inSheet {
            h.app.addDeployment()
            flow = try #require(h.app.addingDeployment)
        } else {
            h.app.switchDeployment()
            guard case .onboarding(let shown) = h.app.phase else { Issue.record("no sign-in page"); return }
            flow = shown
        }
        // Every answer but the one for the user comes at once.
        await h.server.answerChecks()
        flow.urlModel.input = account.deployment.rawValue
        await flow.urlModel.submit()
        flow.showToken()
        await h.server.hold()
        let signIn = Task { await flow.signIn(token: "id-secret") }
        for _ in 0..<200 where await !h.server.waiting { try await Task.sleep(for: .milliseconds(10)) }
        if inSheet { h.app.addingDeployment = nil } else { h.app.switchDeployment() }
        await h.server.resume()
        #expect(await !signIn.value)
        #expect(flow.result == nil && h.app.auth.accounts.account(for: account.deployment)?.signedOut == true)
        #expect(try h.app.auth.vault.tokens(for: account.deployment) == nil)
    }

    @Test func aRefreshedTokenKeepsTheScreens() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        try h.app.auth.vault.setTokens(TokenSet(accessToken: "first", refreshToken: "first", expiresAt: nil, scope: nil), for: account.deployment)
        h.app.select(account)
        let open = try #require(h.app.accountSession)
        #expect(try await #require(h.app.auth.restore(account.deployment)).refresh().accessToken == "next")
        h.app.select(account)
        #expect(h.app.accountSession === open)
    }

    @Test func aNewSignInWritesAgain() async throws {
        let (h, app, one, _) = try await twoAccounts()
        await app.signOut()
        _ = try h.add("one.test", .init())
        #expect(app.openSaved(one.deployment))
        app.accountSession?.drafts.write("after", "left")
        #expect(h.defaults.string(forKey: "\(one.notificationScope).after") == "left")
    }

    @Test func aStartFinishesWhatAnEarlierRunLeft() async throws {
        let (h, _, one, two) = try await twoAccounts()
        let gone = try h.add("gone.test", .init())
        fill([gone], h.defaults)
        h.defaults.set("left", forKey: "voice.sendAfterPause")
        h.app.auth.accounts.remove(gone.deployment)
        h.app.auth.accounts.markSignedOut(one.deployment)
        _ = AppModel(auth: h.app.auth, defaults: h.defaults)
        #expect(left(h, of: one, two, gone) == settings(one).union(session(two)).union(settings(two)))
        #expect(h.defaults.string(forKey: "voice.sendAfterPause") == "left")
    }

    @Test func aDraftTypedWhileTheSessionEndsIsNotKept() async throws {
        let (h, app, one, two) = try await twoAccounts()
        let open = try #require(app.accountSession)
        let chat = ChatScreenModels(session: open, chatID: "chat")
        let newChat = open.makeNewChat()
        chat.composer.text = "before"
        newChat.text = "before"
        #expect(h.defaults.string(forKey: "\(one.notificationScope).agents.draft-input.chat")?.contains("before") == true)
        async let end: Void = app.signOut()
        for index in 0..<50 {
            chat.composer.text = "typed \(index)"
            newChat.text = "typed \(index)"
            await Task.yield()
        }
        await end
        chat.composer.text = "after"
        newChat.text = "after"
        #expect(left(h, of: one, two) == settings(one).union(session(two)).union(settings(two)))
    }

    /// Earlier versions had a project menu on wide windows. What was chosen there would limit the search unseen.
    @Test func aProjectChosenInAnEarlierVersionLimitsNothing() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        h.app.auth.accounts.setCurrent(account.deployment)
        ProjectScopeStore(defaults: h.defaults, namespace: account.notificationScope).setScope(.init(projectID: "project", label: "Project"))
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        let open = try #require(app.accountSession)
        #expect(open.agentsList.projectID == nil)
        #expect(ChatSearchModel(list: open.agentsList).searchProjectID == nil)
    }

    /// A new key needs the account's address or ID in it, or a place in this list.
    @Test func everyKeyNamesItsAccountOrIsOneOfTheApp() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        h.app.auth.accounts.setCurrent(account.deployment)
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        let open = try #require(app.accountSession)
        let chat = ChatScreenModels(session: open, chatID: "chat")
        chat.composer.text = "a draft"
        open.makeNewChat().text = "a draft"
        chat.panel.git.setDiffStyle(.split)
        open.portPreferences.set(.https, workspaceID: "workspace")
        open.agentsList.selectScope("project", label: "Project")
        RecentModels.record("model", in: open.drafts, userID: account.userID)
        app.requireBiometry = true
        await app.signOut()
        let system = Set(UserDefaults(suiteName: UUID().uuidString)!.dictionaryRepresentation().keys)
        let ofTheApp: Set = [
            "coder.accounts.v1", "coder.accounts.current", "coder.device.requireBiometry",
            "accountData.removed", "accountData.assigned", "accountData.previews",
        ]
        let other = Set(h.defaults.dictionaryRepresentation().keys).subtracting(system).subtracting(ofTheApp)
        #expect(other.filter { !$0.contains(account.deployment.rawValue) && !$0.contains(account.userID) }.isEmpty)
    }

    // MARK: Keys of earlier versions

    private let withoutID: Set = ["agents.empty-input", "agents.selected-organization-id", "agents.selected-workspace-id"]
    private let withID: Set = [
        "agents.draft-input.chat", "agents.draft-input.chat.queued.1", "agents.empty-input:project",
        "agents.selected-mcp-server-ids.organization", "agents.reasoning-effort.model",
        "listening-ports-protocol-workspace-workspace",
    ]

    private func has(_ key: String, _ h: RefreshHarness) -> Bool { h.defaults.object(forKey: key) != nil }

    /// The harness has started once already, without an account.
    private func beforeTheUpdate(_ h: RefreshHarness) {
        h.defaults.removeObject(forKey: "accountData.assigned")
        for key in withoutID.union(withID) { h.defaults.set("old", forKey: key) }
    }

    @Test func theOnlyAccountGetsTheOldKeysAtTheFirstStart() async throws {
        let h = try await RefreshHarness()
        let one = try h.add("one.test", .init())
        h.app.auth.accounts.setCurrent(one.deployment)
        beforeTheUpdate(h)
        h.defaults.set("new", forKey: "\(one.notificationScope).agents.draft-input.chat")
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        for key in withoutID.union(withID) {
            #expect(!has(key, h), "\(key)")
            #expect(app.accountSession?.drafts.read(key) == (key == "agents.draft-input.chat" ? "new" : "old"), "\(key)")
        }
    }

    @Test func withSeveralAccountsAnOldKeyGoesToTheOneThatReadsIt() async throws {
        let h = try await RefreshHarness()
        let one = try h.add("one.test", .init()), two = try h.add("two.test", .init())
        h.app.auth.accounts.setCurrent(two.deployment)
        beforeTheUpdate(h)
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        #expect(withoutID.allSatisfy { !has($0, h) && has("\(two.notificationScope).\($0)", h) })
        #expect(withID.allSatisfy { has($0, h) })
        #expect(app.openSaved(one.deployment))
        let drafts = try #require(app.accountSession?.drafts)
        #expect(drafts.read("agents.empty-input") == nil)
        #expect(drafts.read("agents.draft-input.chat") == "old")
        #expect(has("\(one.notificationScope).agents.draft-input.chat", h) && !has("agents.draft-input.chat", h))
        #expect(app.accountSession?.portPreferences.value(workspaceID: "workspace") == .http)
        drafts.write("agents.empty-input:project", nil)
        #expect(drafts.read("agents.empty-input:project") == nil)

        let accounts = h.app.auth.accounts
        func start(after days: Double) {
            AccountData.assignOldKeys(
                accounts: accounts.accounts, current: accounts.current, defaults: h.defaults, now: .now.addingTimeInterval(days * 86400)
            )
        }
        start(after: 6)
        #expect(has("agents.draft-input.chat.queued.1", h))
        start(after: 8)
        #expect(withID.allSatisfy { !has($0, h) })
        #expect(has("\(one.notificationScope).agents.draft-input.chat", h))
    }

    @Test func oldKeysGoWithTheLastAccount() async throws {
        let h = try await RefreshHarness()
        let one = try h.add("one.test", .init()), two = try h.add("two.test", .init())
        h.app.auth.accounts.setCurrent(one.deployment)
        beforeTheUpdate(h)
        let app = AppModel(auth: h.app.auth, defaults: h.defaults)
        await app.signOut()
        #expect(withID.allSatisfy { has($0, h) })
        #expect(app.openSaved(two.deployment))
        await app.signOut()
        #expect(withID.allSatisfy { !has($0, h) })

        beforeTheUpdate(h)
        _ = AppModel(auth: h.app.auth, defaults: h.defaults)
        #expect(withoutID.union(withID).allSatisfy { !has($0, h) })
    }

    // MARK: Previews

    @Test func aPreviewStorageStaysListedUntilItIsGone() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let refused = UUID(), signedInAgain = UUID()
        defaults.set([refused, signedInAgain].map(\.uuidString), forKey: "accountData.previews")
        var tries: [UUID] = []
        await AccountData.removeListedPreviews(defaults: defaults, waits: [.zero, .zero]) { id in
            tries.append(id)
            defaults.set([refused.uuidString], forKey: "accountData.previews")
            return false
        }
        #expect(tries == [refused, refused])
        #expect(defaults.stringArray(forKey: "accountData.previews") == [refused.uuidString])
        await AccountData.removeListedPreviews(defaults: defaults, waits: [.zero, .zero]) { _ in true }
        #expect(!defaults.dictionaryRepresentation().keys.contains("accountData.previews"))
    }

    @Test func aStorageThatIsInUseIsEmptiedAndRemovedLater() async throws {
        let id = UUID()
        var store: WKWebsiteDataStore? = WKWebsiteDataStore(forIdentifier: id)
        let cookie = try #require(HTTPCookie(properties: [.name: "session", .value: "1", .domain: "one.test", .path: "/"]))
        await store?.httpCookieStore.setCookie(cookie)
        #expect(await store?.httpCookieStore.allCookies().isEmpty == false)
        _ = await AppPreviewDataStore.remove(id)
        #expect(await store?.httpCookieStore.allCookies().isEmpty != false)
        store = nil
        var isGone = false
        for _ in 0..<50 where !isGone {
            isGone = await AppPreviewDataStore.remove(id)
            if !isGone { try await Task.sleep(for: .milliseconds(100)) }
        }
        #expect(isGone)
        #expect(await !AppPreviewDataStore.identifiers().contains(id))
    }

    @Test func textsForThePreviewAndTheShareSheetGoAtTheStart() async throws {
        let h = try await RefreshHarness()
        let preview = FileManager.default.temporaryDirectory.appendingPathComponent("composer-text/one")
        let export = FileManager.default.temporaryDirectory.appendingPathComponent("export-one")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("account-data-tests")
        for folder in [preview, export, other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: other) }
        _ = AppModel(auth: h.app.auth, defaults: h.defaults)
        #expect(!FileManager.default.fileExists(atPath: preview.path))
        #expect(!FileManager.default.fileExists(atPath: export.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func theStartGuardForgetsTheAddress() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let guarded = StartGuard(defaults: defaults, isInBackground: { false })
        let one = DeploymentID(baseURL: URL(string: "https://one.test")!)!
        let two = DeploymentID(baseURL: URL(string: "https://two.test")!)!
        guarded.opening(one)
        guarded.forget(two)
        #expect(defaults.string(forKey: "startGuard.deployment") == one.rawValue)
        guarded.forget(one)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("startGuard.") })
    }
}
