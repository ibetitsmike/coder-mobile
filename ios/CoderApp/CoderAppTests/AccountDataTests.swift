import CoderAuth
import CoderModels
import ConversationFeature
import Foundation
import PortsFeature
import Testing
@testable import CoderApp

/// What is on the phone after each way a session can end (DECISIONS P124).
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AccountDataTests {
    private func session(_ account: SavedAccount) -> Set<String> {
        let scope = account.notificationScope, deployment = account.deployment.rawValue
        return [
            "agents.running-uploads.\(scope)", "workspaces.canCreate.\(scope)", "automations.offered.\(scope)",
            "automation.draft.\(scope)", "workspaces.pendingSequences.\(deployment)", "user-selected-proxy.\(deployment)",
            "coder.recent-models.\(account.userID)",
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
        #expect(h.defaults.string(forKey: "before") == "left")
        await app.signOut()
        let after = left(h, of: one, two)
        open.drafts.write(RecentModels.key(userID: one.userID), "left")
        open.panelPreferences.write("agents.right-panel-tabs.chat", "left")
        _ = open.proxies.select(server)
        open.agentsList.selectScope("project", label: "left")
        #expect(left(h, of: one, two) == after)
        #expect(h.defaults.object(forKey: "\(one.notificationScope).agents.project-scope") == nil)
        #expect(h.defaults.object(forKey: ProxyChoiceStore.key(deployment: one.deployment.rawValue)) == nil)
        #expect(after.isSuperset(of: session(two)))
    }

    @Test func aNewSignInWritesAgain() async throws {
        let (h, app, one, _) = try await twoAccounts()
        await app.signOut()
        _ = try h.add("one.test", .init())
        #expect(app.openSaved(one.deployment))
        app.accountSession?.drafts.write("after", "left")
        #expect(h.defaults.string(forKey: "after") == "left")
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
