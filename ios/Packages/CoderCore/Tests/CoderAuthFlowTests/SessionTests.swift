import CoderAPI
@testable import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation
import Synchronization
import Testing

@Suite("Single-flight refresh (docs/02, docs/03 section 2.7)")
struct SessionTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    var vault: CredentialVault { CredentialVault(store: store) }
    let original = TokenSet(accessToken: "old-access", refreshToken: "coder_old_refresh", expiresAt: nil, scope: "coder:all")

    func session(onExpired: @escaping @Sendable () async -> Void = {}) -> SessionCredentials {
        SessionCredentials(
            deployment: localDeployment,
            tokens: original,
            endpoint: TokenEndpoint(http: OAuth2HTTP(transport: server), registration: sampleRegistration),
            vault: vault,
            onExpired: onExpired
        )
    }

    @Test func concurrent401sShareOneRefreshAndPersistBeforeUse() async throws {
        let store = store
        server.on("POST", "/oauth2/tokens") { request in
            #expect(request.formFields["refresh_token"] == "coder_old_refresh")
            try await Task.sleep(for: .milliseconds(50))
            return (200, Data(tokenJSON(access: "new-access", refresh: "coder_new_refresh").utf8))
        }
        try vault.setTokens(original, for: localDeployment)
        let session = session()
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let token = try await session.refreshedToken(after: "old-access")
                    // Whoever receives the new token can already find it in the Keychain.
                    let stored = try CredentialVault(store: store).tokens(for: localDeployment)
                    #expect(stored?.accessToken == token)
                    return token
                }
            }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        #expect(Set(tokens) == ["new-access"])
        #expect(server.count("POST", "/oauth2/tokens") == 1)
        #expect(try await session.accessToken() == "new-access")
    }

    @Test func aStaleFailureAfterRotationDoesNotRefreshAgain() async throws {
        server.on("POST", "/oauth2/tokens", status: 200, json: tokenJSON(access: "new-access", refresh: "coder_new_refresh"))
        let session = session()
        _ = try await session.refreshedToken(after: "old-access")
        let again = try await session.refreshedToken(after: "old-access")
        #expect(again == "new-access")
        #expect(server.count("POST", "/oauth2/tokens") == 1)
    }

    @Test func aRejectedRefreshTokenEndsTheSession() async throws {
        server.on("POST", "/oauth2/tokens", status: 400, json: #"{"error":"invalid_grant","error_description":"The refresh token is invalid or expired"}"#)
        try vault.setTokens(original, for: localDeployment)
        let expired = Counter()
        let session = session { await expired.increment() }
        await #expect(throws: AuthFailure.sessionExpired) { try await session.refreshedToken(after: "old-access") }
        await #expect(throws: AuthFailure.sessionExpired) { try await session.accessToken() }
        #expect(await expired.value == 1)
        #expect(try vault.tokens(for: localDeployment) == nil)
    }

    @Test func theAPIClientRetriesOnceWithTheRefreshedToken() async throws {
        server.on("POST", "/oauth2/tokens", status: 200, json: tokenJSON(access: "new-access", refresh: "coder_new_refresh"))
        server.on("GET", "/api/v2/users/me") { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access" {
                return (200, try Fixture.data("users-me"))
            }
            return (401, Data(#"{"message":"You are signed out or your session has expired. Please sign in again to continue."}"#.utf8))
        }
        let client = APIClient(baseURL: localBase, credentials: session(), transport: server)
        let user = try await client.send(API.getAuthenticatedUser())
        #expect(!user.username.isEmpty)
        #expect(server.count("GET", "/api/v2/users/me") == 2)
    }
}

@Suite("Sign out (docs/02, docs/03 section 2.8)")
struct SignOutTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    let defaults = UserDefaults(suiteName: "coder-tests-\(UUID().uuidString)")!
    var service: AuthService { AuthService(store: store, accounts: AccountDirectory(defaults: defaults), transport: server) }
    let tokens = TokenSet(accessToken: "access", refreshToken: "coder_r_s", expiresAt: nil, scope: "coder:all")

    func seed() throws {
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        try service.vault.setTokens(tokens, for: localDeployment)
        service.accounts.upsert(SavedAccount(deployment: localDeployment, userID: "u", username: "jordan", name: "Jordan Lee", avatarURL: nil, lastUsedAt: .now, signedOut: false))
        service.accounts.setCurrent(localDeployment)
    }

    @Test func revokesTheRefreshTokenThenDeletesLocalTokensAndKeepsTheClient() async throws {
        try seed()
        server.on("POST", "/oauth2/revoke", status: 200)
        let result = await service.signOut(localDeployment)
        #expect((try? result.get()) != nil)
        let revoke = server.requests.first { $0.url?.path() == "/oauth2/revoke" }
        #expect(revoke?.formFields == ["token": "coder_r_s", "client_id": sampleRegistration.clientID])
        #expect(try service.vault.tokens(for: localDeployment) == nil)
        #expect(try service.vault.registration(for: localDeployment) == sampleRegistration)
        #expect(service.accounts.account(for: localDeployment)?.signedOut == true)
        #expect(service.accounts.current == nil)
    }

    @Test func localTokensAreDeletedEvenWhenTheServerIsUnreachable() async throws {
        try seed()
        let result = await service.signOut(localDeployment)
        #expect((try? result.get()) == nil)
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }

    @Test(arguments: [true, false])
    func aRemovedDeploymentIsGoneAtOnceAndThenRevoked(isLive: Bool) async throws {
        try seed()
        server.on("POST", "/oauth2/revoke", status: 200)
        let service = service
        let session = isLive ? service.restore(localDeployment) : nil
        let revocation = service.remove(localDeployment)
        #expect(try service.vault.tokens(for: localDeployment) == nil)
        #expect(try service.vault.registration(for: localDeployment) == nil)
        #expect(service.accounts.accounts.isEmpty)
        await revocation.value
        let revoke = server.requests.first { $0.url?.path() == "/oauth2/revoke" }
        #expect(revoke?.formFields == ["token": "coder_r_s", "client_id": sampleRegistration.clientID])
        if let session { await #expect(throws: AuthFailure.sessionExpired) { try await session.refreshedToken(after: "access") } }
    }

    @Test func removingASignedOutDeploymentAsksTheServerNothing() async throws {
        try seed()
        try service.vault.setTokens(nil, for: localDeployment)
        await service.remove(localDeployment).value
        #expect(server.requests.isEmpty)
    }
}

private struct UnlistedStore: SecureStore {
    let items: InMemorySecureStore
    func read(_ key: SecureStoreKey) throws -> Data? { try items.read(key) }
    func write(_ data: Data, for key: SecureStoreKey) throws { try items.write(data, for: key) }
    func delete(_ key: SecureStoreKey) throws { try items.delete(key) }
    func keys() throws -> [SecureStoreKey] { throw KeychainSecureStore.KeychainError(status: -25308) }
}

@Suite("Sign-ins of an earlier install")
struct EarlierInstallTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    let defaults = UserDefaults(suiteName: "coder-tests-\(UUID().uuidString)")!
    var service: AuthService { AuthService(store: store, accounts: AccountDirectory(defaults: defaults), transport: server) }
    let tokens = TokenSet(accessToken: "access", refreshToken: "coder_r_s", expiresAt: nil, scope: "coder:all")
    let other = DeploymentID(baseURL: URL(string: "https://other.example.com")!)!

    func store(_ deployment: DeploymentID) throws {
        try service.vault.setRegistration(sampleRegistration, for: deployment)
        try service.vault.setTokens(tokens, for: deployment)
    }

    func list(_ deployment: DeploymentID, signedOut: Bool = false) {
        service.accounts.upsert(SavedAccount(deployment: deployment, userID: "u", username: "jordan", name: "Jordan Lee", avatarURL: nil, lastUsedAt: .now, signedOut: signedOut))
    }

    @Test func anUnlistedDeploymentGoesAtOnceAndIsThenRevoked() async throws {
        try store(localDeployment)
        try store(other)
        list(other)
        server.on("POST", "/oauth2/revoke", status: 200)
        let revocation = try #require(service.removeUnlisted())
        #expect(try service.vault.tokens(for: localDeployment) == nil)
        #expect(try service.vault.registration(for: localDeployment) == nil)
        #expect(try service.vault.tokens(for: other) == tokens)
        #expect(try service.vault.registration(for: other) == sampleRegistration)
        await revocation.value
        #expect(server.count("POST", "/oauth2/revoke") == 1)
        #expect(server.requests.first?.formFields == ["token": "coder_r_s", "client_id": sampleRegistration.clientID])
    }

    @Test func anUnfinishedSignInOfThisInstallKeepsItsRegistration() throws {
        service.removeUnlisted()
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        #expect(service.removeUnlisted() == nil)
        #expect(try service.vault.registration(for: localDeployment) == sampleRegistration)
    }

    @Test func aStartThatCouldNotReadTheListLeavesItToTheNextOne() throws {
        try store(localDeployment)
        defaults.set("text", forKey: "coder.accounts.v1")
        #expect(service.removeUnlisted() == nil)
        defaults.removeObject(forKey: "coder.accounts.v1")
        #expect(service.removeUnlisted() != nil)
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }

    @Test func aSignedOutDeploymentInTheListKeepsItsRegistration() throws {
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        list(localDeployment, signedOut: true)
        #expect(service.removeUnlisted() == nil)
        #expect(try service.vault.registration(for: localDeployment) == sampleRegistration)
    }

    @Test(arguments: [Data("[{}]".utf8) as any Sendable, "text"])
    func aListThatCannotBeReadRemovesNothing(stored: any Sendable) throws {
        try store(localDeployment)
        defaults.set(stored, forKey: "coder.accounts.v1")
        #expect(service.removeUnlisted() == nil)
        #expect(try service.vault.tokens(for: localDeployment) == tokens)
        #expect(try service.vault.registration(for: localDeployment) == sampleRegistration)
    }

    @Test func itemsThatCannotBeListedStay() throws {
        try store(localDeployment)
        let service = AuthService(store: UnlistedStore(items: store), accounts: AccountDirectory(defaults: defaults), transport: server)
        #expect(service.removeUnlisted() == nil)
        #expect(try service.vault.tokens(for: localDeployment) == tokens)
    }

    @Test func aSignInWhileTheOldOneIsRevokedStays() async throws {
        try store(localDeployment)
        let (answered, answer) = AsyncStream<Void>.makeStream()
        server.on("POST", "/oauth2/revoke") { _ in
            for await _ in answered { break }
            return (200, Data())
        }
        let revocation = try #require(service.removeUnlisted())
        let new = TokenSet(accessToken: "new", refreshToken: "coder_new", expiresAt: nil, scope: "coder:all")
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        _ = try service.start(NewSignIn(deployment: localDeployment, tokens: new, registration: sampleRegistration))
        answer.yield()
        await revocation.value
        #expect(try service.vault.tokens(for: localDeployment) == new)
        #expect(try service.vault.registration(for: localDeployment) == sampleRegistration)
        #expect(server.requests.first?.formFields["token"] == "coder_r_s")
    }

    @Test(.timeLimit(.minutes(1))) func aServerThatDoesNotAnswerIsLeft() async throws {
        try store(localDeployment)
        server.on("POST", "/oauth2/revoke") { _ in
            try await Task.sleep(for: .seconds(600))
            return (200, Data())
        }
        await service.removeUnlisted(revokingWithin: .milliseconds(50))?.value
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }
}

@Suite("Pasted session tokens (DECISIONS O18)")
struct PastedTokenTests {
    let server = StubTransport()
    let store = InMemorySecureStore()
    let service: AuthService

    init() {
        let defaults = UserDefaults(suiteName: "coder-tests-\(UUID().uuidString)")!
        service = AuthService(store: store, accounts: AccountDirectory(defaults: defaults), transport: server)
    }

    /// A new launch: the same Keychain, no live sessions.
    private func relaunched() -> AuthService {
        AuthService(store: store, accounts: service.accounts, transport: server)
    }

    @Test func aTokenIsRestoredWithoutAClientRegistration() async throws {
        _ = try service.start(NewSignIn(pastedToken: "id-secret", on: localDeployment))
        let restored = try #require(relaunched().restore(localDeployment))
        #expect(try await restored.accessToken() == "id-secret")
    }

    @Test func aRejectedTokenEndsTheSessionWithoutARefresh() async throws {
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        let expired = Atomic(0)
        let session = try service.start(NewSignIn(pastedToken: "id-secret", on: localDeployment), onExpired: { expired.add(1, ordering: .relaxed) })
        await #expect(throws: AuthFailure.sessionExpired) { try await session.refreshedToken(after: "id-secret") }
        #expect(expired.load(ordering: .relaxed) == 1)
        #expect(server.requests.isEmpty)
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }

    @Test(arguments: [200, 401])
    func signOutLogsTheTokenOutAndNeverSendsItToTheOAuthClient(status: Int) async throws {
        try service.vault.setRegistration(sampleRegistration, for: localDeployment)
        _ = try service.start(NewSignIn(pastedToken: "id-secret", on: localDeployment))
        server.on("POST", "/api/v2/users/logout", status: status)
        let result = await relaunched().signOut(localDeployment)
        #expect((try? result.get()) != nil)
        #expect(server.requests.map { $0.url?.path() } == ["/api/v2/users/logout"])
        #expect(server.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer id-secret")
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }

    @Test func aFailedLogOutIsReportedAndStillDeletesTheToken() async throws {
        _ = try service.start(NewSignIn(pastedToken: "id-secret", on: localDeployment))
        server.on("POST", "/api/v2/users/logout", status: 500)
        let result = await service.signOut(localDeployment)
        #expect((try? result.get()) == nil)
        #expect(try service.vault.tokens(for: localDeployment) == nil)
    }

    @Test func tokensStoredByAnOlderVersionAreNotPasted() throws {
        let stored = Data(#"{"accessToken":"a","refreshToken":"r","scope":"coder:all"}"#.utf8)
        #expect(try JSONDecoder().decode(TokenSet.self, from: stored).isPasted == false)
    }

    @Test(arguments: [
        ("  id-secret\n", "id-secret"), ("", nil), (" \n", nil), ("two words", nil), ("tok\u{e9}n", nil),
    ] as [(String, String?)])
    func pastedTextIsTrimmedAndChecked(text: String, token: String?) {
        #expect(SessionToken.parse(text) == token)
    }

    @Test func theTokenPageIsTheOneTheCLIOpens() {
        #expect(SessionToken.pageURL(on: localDeployment).absoluteString == "http://127.0.0.1:3000/cli-auth")
    }
}

@Suite("Saved accounts")
struct AccountDirectoryTests {
    @Test func mostRecentFirstAndUpsertReplaces() {
        let directory = AccountDirectory(defaults: UserDefaults(suiteName: "coder-tests-\(UUID().uuidString)")!)
        let a = DeploymentID(baseURL: URL(string: "https://a.example.com")!)!
        let b = DeploymentID(baseURL: URL(string: "https://b.example.com")!)!
        directory.upsert(SavedAccount(deployment: a, userID: "1", username: "u", name: "", avatarURL: nil, lastUsedAt: Date(timeIntervalSince1970: 10), signedOut: false))
        directory.upsert(SavedAccount(deployment: b, userID: "2", username: "u", name: "", avatarURL: nil, lastUsedAt: Date(timeIntervalSince1970: 20), signedOut: false))
        directory.upsert(SavedAccount(deployment: a, userID: "1", username: "u2", name: "", avatarURL: nil, lastUsedAt: Date(timeIntervalSince1970: 30), signedOut: false))
        #expect(directory.accounts.map(\.deployment) == [a, b])
        #expect(directory.accounts.first?.username == "u2")
        directory.setCurrent(b)
        #expect(directory.current?.deployment == b)
        directory.remove(b)
        #expect(directory.current == nil)
        #expect(directory.accounts.count == 1)
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
