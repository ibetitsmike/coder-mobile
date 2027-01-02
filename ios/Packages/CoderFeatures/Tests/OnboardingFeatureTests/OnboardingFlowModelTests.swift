import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import CoderTestSupport
import Foundation
@testable import OnboardingFeature
import Synchronization
import Testing

@MainActor
@Suite("Onboarding flow (docs/10)")
struct OnboardingFlowModelTests {
    @MainActor private final class FinishBox {
        var notifications: NotificationSettings?
        var biometry: Bool?
        var username: String?
    }

    private final class TokenRequestBox: @unchecked Sendable {
        var grantType: String?
        var code: String?
    }

    private struct Flow {
        var model: OnboardingFlowModel
        var accounts: AccountDirectory
        var finish: FinishBox
    }

    private func makeFlow(server: StubTransport, startAtURL: Bool = true, store: any SecureStore = InMemorySecureStore(),
        accountDefaults: UserDefaults = UserDefaults(suiteName: "test-\(UUID())")!,
        onSessionEnded: @escaping @MainActor (SavedAccount) -> Void = { _ in },
        onOpenSaved: @escaping @MainActor (DeploymentID) -> Bool = { _ in false }) -> Flow {
        let finish = FinishBox()
        let defaults = UserDefaults(suiteName: "test-\(UUID())")!
        let accounts = AccountDirectory(defaults: accountDefaults)
        let auth = AuthService(store: store, accounts: accounts, transport: server)
        let model = OnboardingFlowModel(
            auth: auth,
            startAtURL: startAtURL,
            onSessionEnded: onSessionEnded,
            onOpenSaved: onOpenSaved,
            onSessionExpired: { _ in },
            defaults: defaults
        ) { result, biometry in
            let scope = NotificationSettings.scope(deployment: result.account.deployment.rawValue, userID: result.account.userID)
            finish.notifications = NotificationSettings.load(from: defaults, scope: scope)
            finish.biometry = biometry
            finish.username = result.account.username
        }
        return Flow(model: model, accounts: accounts, finish: finish)
    }

    /// The routes of a reachable Coder deployment with OAuth2 on.
    private func scriptHappyDeployment(_ server: StubTransport) throws {
        server.on("GET", "/api/v2/buildinfo", status: 200, try Fixture.data("buildinfo"))
        server.on("GET", "/.well-known/oauth-authorization-server", status: 200, try Fixture.data("well-known-oauth-authorization-server"))
        server.on("POST", "/oauth2/register", status: 201, try Fixture.data("oauth2-register"))
    }

    /// The routes the sign-in itself needs: the code exchange and the user.
    private func scriptTokenAndUser(_ server: StubTransport) -> TokenRequestBox {
        let box = TokenRequestBox()
        server.on("POST", "/oauth2/tokens") { request in
            let fields = request.formFields
            box.grantType = fields["grant_type"]
            box.code = fields["code"]
            return (200, Data(tokenJSON(access: "coder_access", refresh: "coder_refresh").utf8))
        }
        server.on("GET", "/api/v2/users/me", status: 200, try! Fixture.data("users-me"))
        return box
    }

    private func runCheck(_ model: OnboardingFlowModel) async {
        model.urlModel.input = "http://127.0.0.1:3000"
        await model.urlModel.submit()
    }

    /// A presenter that accepts the consent page and answers with a code.
    private func signInThroughBrowser(_ model: OnboardingFlowModel) async {
        await model.signIn(present: { url, _ in
            let state = Self.state(of: url) ?? ""
            return URL(string: "coder-ios://oauth2/callback?code=abc&state=\(state)")!
        })
    }

    private static func state(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "state" }?
            .value
    }

    @Test func aSuccessfulCheckShowsTheDeployment() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)

        await runCheck(flow.model)

        #expect(flow.model.urlModel.phase == .found && flow.model.path.isEmpty)
        #expect(flow.model.report?.address.displayHost == "127.0.0.1:3000")
        #expect(flow.model.report?.version.isEmpty == false)
    }

    /// Nobody signs in to another address than the field shows.
    @Test func anEditForgetsWhatWasFound() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)
        #expect(flow.model.tokenAddress != nil)

        flow.model.urlModel.input += "1"
        #expect(flow.model.urlModel.phase == .editing)
        #expect(flow.model.report == nil && flow.model.tokenAddress == nil)
        let requests = server.requests.count
        await signInThroughBrowser(flow.model)
        flow.model.showToken()
        #expect(server.requests.count == requests && flow.model.path.isEmpty)
    }

    /// The answer for the address before the edit comes late.
    @Test(arguments: [true, false])
    func anEditDuringTheCheckDropsItsAnswer(fails: Bool) async throws {
        let failure = ConnectFailureReport(failure: .notCoder(host: "a.example.com"), lastRequest: "", diagnostics: "")
        var answer: CheckedContinuation<Void, Never>?
        let model = DeploymentURLModel(check: { address in
            if address.displayHost == "a.example.com" {
                await withCheckedContinuation { answer = $0 }
                return fails ? failure : nil
            }
            return fails ? nil : failure
        })
        model.input = "a.example.com"
        let first = Task { await model.submit() }
        while answer == nil { await Task.yield() }
        #expect(model.phase == .checking)
        model.input = "b.example.com"
        #expect(model.phase == .editing)
        await model.submit()
        let second = model.phase
        answer?.resume()
        await first.value
        #expect(model.phase == second && second == (fails ? .found : .failed(failure)))
    }

    @Test func aPauseChecksTheAddressButOpensNoSession() async throws {
        var checks = 0, opened = 0
        let model = DeploymentURLModel(check: { _ in checks += 1; return nil }, openSaved: { _ in opened += 1; return true })
        model.input = "coder"
        await model.checkAfterPause()
        #expect(checks == 0 && !model.showsInvalidInput)
        model.endEditing()
        #expect(model.showsInvalidInput)

        model.input = "coder.example.com"
        #expect(!model.showsInvalidInput)
        let typing = Task { await model.checkAfterPause() }
        typing.cancel()
        await typing.value
        #expect(checks == 0)
        await model.checkAfterPause()
        await model.checkAfterPause()
        #expect(checks == 1 && opened == 0 && model.phase == .found)
    }

    @Test func aSavedSessionOpensWhileACheckRuns() async throws {
        let (stream, answer) = AsyncStream<Void>.makeStream()
        var checks = 0, opened: [String] = [], isSaved = false
        let model = DeploymentURLModel(
            check: { _ in checks += 1; for await _ in stream { break }; return nil },
            openSaved: { address in
                if isSaved { opened.append(address.displayHost) }
                return isSaved
            }
        )
        model.input = "coder.example.com"
        let check = Task { await model.checkAfterPause() }
        while model.phase != .checking { try await Task.sleep(for: .milliseconds(5)) }
        await model.submit()
        #expect(checks == 1 && opened.isEmpty)
        isSaved = true
        await model.submit()
        let recent = try #require(DeploymentAddress("https://other.example.com"))
        await model.choose(RecentDeployment(address: recent, lastUsedAt: .now, signedOut: false))
        #expect(checks == 1 && opened == ["coder.example.com", "other.example.com"])
        answer.finish()
        await check.value
        #expect(model.phase == .editing)
    }

    @Test func theSheetKeepsTheAddressAndEndsTheSignIn() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let flow = makeFlow(server: server, startAtURL: false)
        flow.model.keepConnectingInSheet()
        #expect(!flow.model.isConnecting)
        flow.model.connect()
        await runCheck(flow.model)
        flow.model.showToken()
        flow.model.closeConnect()
        #expect(!flow.model.isConnecting && flow.model.path.isEmpty && flow.model.report != nil)

        flow.model.keepConnectingInSheet()
        #expect(flow.model.isConnecting)
        await flow.model.signIn(present: { url, _ in
            flow.model.closeConnect()
            return URL(string: "coder-ios://oauth2/callback?code=abc&state=\(Self.state(of: url) ?? "")")!
        })
        #expect(flow.model.result == nil && flow.accounts.accounts.isEmpty)

        flow.model.connect()
        await signInThroughBrowser(flow.model)
        #expect(!flow.model.isConnecting && flow.model.path == [.ready])
    }

    @Test(arguments: [true, false])
    func aSignedInDeploymentOpensWithoutACheck(opens: Bool) async throws {
        let address = try #require(DeploymentAddress("https://coder.example.com"))
        var checks = 0
        let model = DeploymentURLModel(check: { _ in checks += 1; return nil }, openSaved: { _ in opens })
        await model.choose(RecentDeployment(address: address, lastUsedAt: .now, signedOut: !opens))
        #expect(checks == (opens ? 0 : 1))
        model.input = "coder.example.com"
        await model.submit()
        #expect(checks == (opens ? 0 : 2) && model.phase == (opens ? .editing : .found))
    }

    /// The stored text is what earlier versions wrote.
    @Test(arguments: ["c\u{043E}der.example.com", "xn--cder-55d.example.com"])
    func aSavedDeploymentInAnotherScriptStaysOneAccount(typed: String) throws {
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID())"))
        defaults.set(Data(#"""
        [{"deployment":{"rawValue":"https://xn--cder-55d.example.com"},"userID":"u1","username":"ada","name":"Ada","lastUsedAt":0,"signedOut":false}]
        """#.utf8), forKey: "coder.accounts.v1")
        let flow = makeFlow(server: StubTransport(), accountDefaults: defaults)
        let accounts = flow.accounts
        let recents = flow.model.urlModel.recents
        #expect(recents.map(\.address.displayHost) == ["xn--cder-55d.example.com"])

        let address = try #require(DeploymentAddress(typed))
        #expect(recents.map(\.address) == [address])
        let deployment = try #require(DeploymentID(baseURL: address.baseURL))
        var saved = try #require(accounts.account(for: deployment))
        saved.lastUsedAt = .now
        accounts.upsert(saved)
        #expect(accounts.accounts == [saved])
    }

    @Test func aMetadata404ReportsOAuthDisabledWithDiagnostics() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        server.on("GET", "/.well-known/oauth-authorization-server", status: 404, json: #"{"message":"Route not found."}"#)
        let flow = makeFlow(server: server)

        await runCheck(flow.model)

        guard case .failed(let report) = flow.model.urlModel.phase else {
            Issue.record("expected a failed phase, got \(String(describing: flow.model.urlModel.phase))")
            return
        }
        #expect(report.failure == .oauthDisabled(host: "127.0.0.1:3000"))
        #expect(report.lastRequest.contains("/.well-known/oauth-authorization-server"))
        #expect(report.diagnostics.contains("Deployment: http://127.0.0.1:3000"))
        #expect(flow.model.path.isEmpty)
    }

    @Test func anUnreachableDeploymentReportsNetworkFailure() async throws {
        let flow = makeFlow(server: StubTransport())

        await runCheck(flow.model)

        guard case .failed(let report) = flow.model.urlModel.phase else {
            Issue.record("expected a failed phase, got \(String(describing: flow.model.urlModel.phase))")
            return
        }
        guard case .network = report.failure else {
            Issue.record("expected .network, got \(report.failure)")
            return
        }
    }

    @Test func signInExchangesTheCodeLoadsTheUserAndRecordsTheAccount() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let tokenRequest = scriptTokenAndUser(server)
        let flow = makeFlow(server: server)

        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)

        #expect(tokenRequest.grantType == "authorization_code")
        #expect(tokenRequest.code == "abc")
        #expect(flow.model.path.last == .ready)
        #expect(flow.model.identity?.username == "jordan")
        #expect(flow.model.isSigningIn == false)
        let current = try #require(flow.accounts.current)
        #expect(current.deployment == localDeployment)
        #expect(current.signedOut == false)
    }

    @Test(arguments: [true, false])
    func aPastedTokenSignsInWithAndWithoutOAuth(oauth: Bool) async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        if !oauth { server.on("GET", "/.well-known/oauth-authorization-server", status: 404, json: "{}") }
        server.on("GET", "/api/v2/users/me", status: 200, try Fixture.data("users-me"))
        let flow = makeFlow(server: server)
        await runCheck(flow.model)

        flow.model.showToken()
        #expect(flow.model.path == [.token])
        #expect(flow.model.tokenPageURL?.absoluteString == "http://127.0.0.1:3000/cli-auth")
        await flow.model.signIn(token: " id-secret\n")

        let request = try #require(server.requests.last)
        #expect(request.url?.path() == "/api/v2/users/me")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer id-secret")
        #expect(server.count("POST", "/oauth2/tokens") == 0)
        #expect(flow.model.path.last == .ready)
        #expect(flow.model.identity?.username == "jordan")
        #expect(flow.accounts.current?.deployment == localDeployment)
    }

    @Test func aRejectedTokenKeepsTheSessionThatIsSignedIn() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        var ended = 0
        let flow = makeFlow(server: server, onSessionEnded: { _ in ended += 1 })
        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)
        let session = try #require(flow.model.result?.session)

        flow.model.showToken()
        server.on("GET", "/api/v2/users/me", status: 401, json: #"{"message":"API key is invalid."}"#)
        await flow.model.signIn(token: "id-wrong")

        #expect(flow.model.tokenError?.contains("did not accept") == true)
        #expect(flow.model.path.last == .token)
        #expect(flow.model.isSigningIn == false)
        #expect(ended == 0)
        #expect(flow.accounts.current?.signedOut == false)
        #expect(try await session.accessToken() == "coder_access")
    }

    /// The deployment can be signed in to while its page is open, in another window.
    @Test func noSignInRunsOverALiveSession() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        var opens = false
        let flow = makeFlow(server: server, onOpenSaved: { _ in opens })
        await runCheck(flow.model)
        flow.model.showToken()
        opens = true
        let requests = server.requests.count
        #expect(await flow.model.signIn(token: "id-secret"))
        await signInThroughBrowser(flow.model)
        #expect(server.requests.count == requests && flow.model.result == nil && flow.accounts.accounts.isEmpty)
    }

    /// Typing its address must not cost a session its client, whatever the server answers.
    @Test(arguments: [200, 401, 404, 502])
    func aCheckAfterAPauseLeavesALiveSessionAlone(status: Int) async throws {
        let server = StubTransport(), store = InMemorySecureStore()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        var opened = 0, opens = false
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID())"))
        let flow = makeFlow(server: server, store: store, accountDefaults: defaults)
        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)
        let session = try #require(flow.model.result?.session)
        let vault = CredentialVault(store: store), deployment = session.deployment
        let client = try #require(try vault.registration(for: deployment))
        let body = #"{"error":"invalid_token","error_description":"Client not found"}"#
        server.on("GET", client.registrationClientURI.path(), status: status, json: body)
        let registrations = server.count("POST", "/oauth2/register")

        let again = makeFlow(server: server, store: store, accountDefaults: defaults, onOpenSaved: { _ in
            if opens { opened += 1 }
            return opens
        })
        again.model.urlModel.input = "http://127.0.0.1:3000"
        await again.model.urlModel.checkAfterPause()
        #expect(again.model.urlModel.phase == .found && again.model.report != nil)
        #expect(try vault.registration(for: deployment) == client)
        #expect(try await session.accessToken() == "coder_access")
        #expect(server.count("POST", "/oauth2/register") == registrations)
        #expect(server.count("GET", client.registrationClientURI.path()) == 0)

        opens = true
        await signInThroughBrowser(again.model)
        #expect(opened == 1 && again.model.result == nil)
        // A session that does not open signs in after the whole check.
        opens = false
        await signInThroughBrowser(again.model)
        #expect((again.model.result != nil) == (status == 200 || status == 401))
        if status == 404 || status == 502 { #expect(try vault.registration(for: deployment) == client) }
    }

    @Test func textThatIsNoTokenIsNotSent() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)
        flow.model.showToken()
        await flow.model.signIn(token: "not a token")
        #expect(flow.model.tokenError != nil)
        #expect(server.count("GET", "/api/v2/users/me") == 0)
    }

    @Test func aDeploymentThatSignsInElsewhereNamesTheAddress() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let metadata = String(decoding: try Fixture.data("well-known-oauth-authorization-server"), as: UTF8.self)
            .replacingOccurrences(of: "http://127.0.0.1:3000", with: "https://coder.example.com")
        server.on("GET", "/.well-known/oauth-authorization-server", status: 200, json: metadata)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)

        guard case .failed(let report) = flow.model.urlModel.phase else {
            Issue.record("expected a failed phase")
            return
        }
        #expect(report.failure == .otherAddress(host: "127.0.0.1:3000", address: "https://coder.example.com"))
        #expect(report.failure.message.contains("https://coder.example.com"))
        #expect(flow.model.tokenAddress != nil)
        #expect(server.count("POST", "/oauth2/register") == 0)
    }

    @Test func aDeploymentThatIsUnreachableOrTooOldTakesNoToken() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)
        #expect(flow.model.tokenAddress != nil)
        server.on("GET", "/api/v2/buildinfo", status: 200, json: #"{"version":"v2.1.0","oauth2_provider":true}"#)
        await runCheck(flow.model)
        #expect(flow.model.tokenAddress == nil)
        let unreachable = makeFlow(server: StubTransport())
        await runCheck(unreachable.model)
        #expect(unreachable.model.tokenAddress == nil)
    }

    @Test func cancellingTheBrowserKeepsTheFoundDeployment() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)

        await flow.model.signIn(present: { _, _ in throw AuthFailure.cancelled })

        #expect(flow.model.signInError == nil)
        #expect(flow.model.urlModel.phase == .found)
        #expect(flow.model.isSigningIn == false)
    }

    @Test func anAccessDeniedCallbackShowsAnInlineError() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)

        await flow.model.signIn(present: { url, _ in
            let state = Self.state(of: url) ?? ""
            return URL(string: "coder-ios://oauth2/callback?error=access_denied&state=\(state)")!
        })

        #expect(flow.model.signInError != nil)
        #expect(flow.model.urlModel.phase == .found)
    }

    @Test func continueEntersWithTheSavedNotificationAndBiometryChoices() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)

        flow.model.requireBiometry = true
        #expect(flow.model.notifications == NotificationSettings(questions: true, finishedTurns: true))
        flow.model.notifications.buildFailures = true
        flow.model.finish()

        #expect(flow.finish.biometry == true)
        #expect(flow.finish.username == "jordan")
        #expect(flow.finish.notifications == NotificationSettings(questions: true, finishedTurns: true, buildFailures: true))
    }

    @Test func notNowEntersWithEverythingOff() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let flow = makeFlow(server: server)
        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)

        flow.model.requireBiometry = true
        flow.model.finishWithDefaults()

        #expect(flow.finish.biometry == false)
        #expect(flow.finish.notifications == NotificationSettings())
    }

    private static let jordan = SavedAccount(
        deployment: localDeployment, userID: "10000023-0000-4000-8000-000000000035", username: "jordan", name: "Jordan Lee",
        avatarURL: nil, lastUsedAt: .distantPast, signedOut: false
    )

    @Test func anEarlierAccountEndsOnceTheUserIsKnown() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let ended = Mutex([SavedAccount]())
        let userData = try Fixture.data("users-me")
        server.on("GET", "/api/v2/users/me") { _ in
            #expect(ended.withLock { $0.isEmpty })
            return (200, userData)
        }
        let flow = makeFlow(server: server, onSessionEnded: { account in
            ended.withLock { $0.append(account) }
        })
        flow.accounts.upsert(Self.jordan)
        let previous = try #require(flow.accounts.account(for: localDeployment))

        await runCheck(flow.model)
        await signInThroughBrowser(flow.model)

        #expect(ended.withLock { $0 } == [previous])
        #expect(flow.accounts.account(for: localDeployment)?.signedOut == false)
        #expect(server.count("POST", "/oauth2/revoke") == 0)
    }

    enum Failure: CaseIterable { case status, connection, answer, storage, back, close }

    @Test(arguments: Failure.allCases)
    func aSignInThatFailsIsRevokedOnceAndChangesNothing(_ failure: Failure) async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let revoked = Mutex([String]())
        server.on("POST", "/oauth2/revoke") { request in
            revoked.withLock { $0.append(request.formFields["token"] ?? "") }
            return (200, Data())
        }
        let store = FullStore()
        var ended = 0
        let flow = makeFlow(server: server, store: store, onSessionEnded: { _ in ended += 1 })
        flow.accounts.upsert(Self.jordan)
        let before = flow.accounts.accounts
        await runCheck(flow.model)
        let asked = AsyncStream.makeStream(of: Void.self)
        switch failure {
        case .status: server.on("GET", "/api/v2/users/me", status: 500, json: #"{"message":"failed"}"#)
        case .connection: server.on("GET", "/api/v2/users/me") { _ in throw URLError(.networkConnectionLost) }
        case .answer: server.on("GET", "/api/v2/users/me", status: 200, json: "[]")
        case .storage: store.isFull.withLock { $0 = true }
        case .back, .close:
            server.on("GET", "/api/v2/users/me") { _ in
                asked.continuation.yield()
                try await Task.sleep(for: .seconds(30))
                throw URLError(.timedOut)
            }
        }
        let signIn = Task { await signInThroughBrowser(flow.model) }
        if failure == .back || failure == .close {
            for await _ in asked.stream { break }
            if failure == .back { flow.model.closeConnect() } else { flow.model.leaveSignIn() }
        }
        await signIn.value
        for _ in 0..<200 where revoked.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }

        #expect(revoked.withLock { $0 } == ["coder_refresh"])
        #expect((flow.model.signInError == nil) == (failure == .back || failure == .close))
        #expect(flow.model.result == nil && !flow.model.isSigningIn && flow.model.path.last != .ready)
        #expect(ended == 0 && flow.accounts.accounts == before)
        #expect(!store.wroteTokens)
    }

    @Test func nobodyLeavesWhileTheSessionIsStored() async throws {
        let server = StubTransport()
        try scriptHappyDeployment(server)
        _ = scriptTokenAndUser(server)
        let store = FullStore()
        let flow = makeFlow(server: server, store: store)
        await runCheck(flow.model)
        let left = AsyncStream.makeStream(of: Bool.self)
        store.onTokens.withLock {
            $0 = {
                Task { @MainActor in
                    left.continuation.yield(flow.model.result != nil)
                    flow.model.leaveSignIn()
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        await signInThroughBrowser(flow.model)
        var wasSignedIn: Bool?
        for await value in left.stream { wasSignedIn = value; break }
        #expect(wasSignedIn == true)
        #expect(flow.model.result != nil)
    }
}

/// Takes no tokens once it is full.
private final class FullStore: SecureStore {
    private let items = InMemorySecureStore()
    private let wrote = Mutex(false)
    let isFull = Mutex(false)
    let onTokens = Mutex<(@Sendable () -> Void)?>(nil)
    var wroteTokens: Bool { wrote.withLock { $0 } }

    func read(_ key: SecureStoreKey) throws -> Data? { try items.read(key) }
    func delete(_ key: SecureStoreKey) throws { try items.delete(key) }
    func keys() throws -> [SecureStoreKey] { try items.keys() }
    func write(_ data: Data, for key: SecureStoreKey) throws {
        if key.item == .tokens {
            if isFull.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            wrote.withLock { $0 = true }
            onTokens.withLock { $0 }?()
        }
        try items.write(data, for: key)
    }
}
