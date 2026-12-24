import CoderAPI
@testable import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation
import Testing

/// Rotates refresh tokens per grant family as docs/03 section 2.7 says: the
/// presented refresh token must be the family's live one, else
/// `invalid_grant`. Revoking an unknown or spent token answers 200 and
/// changes nothing (section 2.8).
final class RotatingServer: @unchecked Sendable {
    private let lock = NSLock()
    /// Family to live version; a missing family is revoked.
    private var live: [String: Int] = [:]
    private var gate: CheckedContinuation<Void, Never>?
    private var holdNextRefresh = false
    private var seen = 0

    var refreshesSeen: Int { lock.withLock { seen } }

    func issue(family: String) -> TokenSet {
        lock.withLock { live[family] = 1 }
        return Self.pair(family, 1)
    }

    static func pair(_ family: String, _ version: Int) -> TokenSet {
        TokenSet(accessToken: "\(family)_a_\(version)", refreshToken: "coder_\(family)_\(version)", expiresAt: nil, scope: "coder:all")
    }

    func liveRefreshToken(_ family: String) -> String? {
        lock.withLock { live[family].map { "coder_\(family)_\($0)" } }
    }

    /// The next refresh rotates at once but holds its reply until `release()`.
    func holdNext() { lock.withLock { holdNextRefresh = true } }

    func release() async throws {
        while true {
            let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                defer { self.gate = nil }
                return self.gate
            }
            if let gate { return gate.resume() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func install(on transport: StubTransport) {
        transport.on("POST", "/oauth2/tokens") { [self] request in
            let parts = (request.formFields["refresh_token"] ?? "").split(separator: "_")
            let family = String(parts[1]), version = Int(parts[2])!
            let (rotated, hold) = lock.withLock { () -> (Bool, Bool) in
                seen += 1
                guard live[family] == version else { return (false, false) }
                live[family] = version + 1
                defer { holdNextRefresh = false }
                return (true, holdNextRefresh)
            }
            guard rotated else {
                return (400, Data(#"{"error":"invalid_grant","error_description":"The refresh token is invalid or expired"}"#.utf8))
            }
            if hold { await withCheckedContinuation { continuation in lock.withLock { gate = continuation } } }
            let next = Self.pair(family, version + 1)
            return (200, Data(tokenJSON(access: next.accessToken, refresh: next.refreshToken!).utf8))
        }
        transport.on("POST", "/oauth2/revoke") { [self] request in
            let parts = (request.formFields["token"] ?? "").split(separator: "_")
            if parts.count == 3, let version = Int(parts[2]) {
                let family = String(parts[1])
                lock.withLock { if live[family] == version { live[family] = nil } }
            }
            return (200, Data())
        }
    }
}

/// Sessions replaced by a switch, a sign-out or another sign-in to the same
/// deployment (state machine audit queue #2, findings 1 to 3 and 5).
@Suite("One live session per deployment")
struct SessionReplacementTests {
    let transport = StubTransport()
    let server = RotatingServer()
    let auth: AuthService

    init() {
        auth = AuthService(
            store: InMemorySecureStore(),
            accounts: AccountDirectory(defaults: UserDefaults(suiteName: "coder-tests-\(UUID().uuidString)")!),
            transport: transport
        )
    }

    func seed(_ tokens: TokenSet) throws {
        server.install(on: transport)
        try auth.vault.setRegistration(sampleRegistration, for: localDeployment)
        try auth.vault.setTokens(tokens, for: localDeployment)
        auth.accounts.upsert(SavedAccount(deployment: localDeployment, userID: "u", username: "jordan", name: "Jordan Lee", avatarURL: nil, lastUsedAt: .now, signedOut: false))
        auth.accounts.setCurrent(localDeployment)
    }

    /// Switching A -> B -> A restores A again while the first session's
    /// tasks still run.
    @Test func restoringAgainReusesTheLiveSession() async throws {
        try seed(server.issue(family: "A"))
        let expired = Calls()
        let first = try #require(auth.restore(localDeployment) { await expired.increment() })
        let second = try #require(auth.restore(localDeployment) { await expired.increment() })
        #expect(first === second)

        #expect(try await first.refreshedToken(after: "A_a_1") == "A_a_2")
        #expect(try await second.refreshedToken(after: "A_a_1") == "A_a_2")

        #expect(server.refreshesSeen == 1)
        #expect(try auth.vault.tokens(for: localDeployment)?.refreshToken == "coder_A_2")
        #expect(await expired.count == 0)
    }

    /// "Add Deployment" or "Sign in again" over a live session.
    @Test func aReplacedSessionStopsWithoutTouchingTheNewSignIn() async throws {
        try seed(server.issue(family: "A"))
        let oldExpired = Calls()
        let old = try #require(auth.restore(localDeployment) { await oldExpired.increment() })
        let new = try await signIn(auth, server.issue(family: "B"), transport: transport)

        await #expect(throws: AuthFailure.sessionExpired) { try await old.refreshedToken(after: "A_a_1") }

        #expect(server.refreshesSeen == 0)
        #expect(server.liveRefreshToken("A") == "coder_A_1")
        #expect(try auth.vault.tokens(for: localDeployment)?.refreshToken == "coder_B_1")
        #expect(try await new.accessToken() == "B_a_1")
        #expect(await oldExpired.count == 0)
    }

    /// A task of the signed-out session gets a 401 after the next sign-in.
    @Test func aSignedOutSessionLeavesTheNextSignInsPair() async throws {
        try seed(server.issue(family: "A"))
        let oldExpired = Calls()
        let old = try #require(auth.restore(localDeployment) { await oldExpired.increment() })
        _ = await auth.signOut(localDeployment)
        #expect(server.liveRefreshToken("A") == nil)
        let new = try await signIn(auth, server.issue(family: "B"), transport: transport)

        await #expect(throws: AuthFailure.sessionExpired) { try await old.refreshedToken(after: "A_a_1") }

        #expect(server.liveRefreshToken("B") == "coder_B_1")
        #expect(try auth.vault.tokens(for: localDeployment)?.refreshToken == "coder_B_1")
        #expect(try await new.accessToken() == "B_a_1")
        #expect(await oldExpired.count == 0)
    }

    /// Sign-out while the server already rotated and the reply is on its way.
    @Test func signOutDuringARefreshRevokesTheRotatedPair() async throws {
        try seed(server.issue(family: "A"))
        let session = try #require(auth.restore(localDeployment))
        server.holdNext()
        let refresh = Task { try await session.refreshedToken(after: "A_a_1") }
        while server.refreshesSeen == 0 { try await Task.sleep(for: .milliseconds(5)) }

        let auth = auth
        let signOut = Task { await auth.signOut(localDeployment) }
        while signOutPending(auth, session) { try await Task.sleep(for: .milliseconds(5)) }
        try await server.release()
        _ = await signOut.value
        _ = try? await refresh.value

        #expect(server.liveRefreshToken("A") == nil)
        #expect(try auth.vault.tokens(for: localDeployment) == nil)
        #expect(auth.accounts.account(for: localDeployment)?.signedOut == true)
    }

    /// A refresh whose Keychain write failed leaves an older pair stored.
    @Test func signOutDeletesAStoredPairTheSessionNoLongerHolds() async throws {
        let first = server.issue(family: "A")
        try seed(first)
        let session = try #require(auth.restore(localDeployment))
        #expect(try await session.refreshedToken(after: "A_a_1") == "A_a_2")
        try auth.vault.setTokens(first, for: localDeployment)

        _ = await auth.signOut(localDeployment)

        #expect(server.liveRefreshToken("A") == nil)
        #expect(try auth.vault.tokens(for: localDeployment) == nil)
    }

    /// Bootstrap's profile arrives after the user signed out.
    @Test(arguments: [
        ("/icon/me.svg", "https://coder.example.com/icon/me.svg"), ("https://cdn.example.com/a.png", "https://cdn.example.com/a.png"),
    ])
    func aPictureResolvesAgainstItsOwnDeployment(avatar: String, picture: String) throws {
        let deployment = try #require(DeploymentID(baseURL: URL(string: "https://coder.example.com")!))
        let account = SavedAccount(
            deployment: deployment, userID: "u", username: "a", name: "", avatarURL: URL(string: avatar), lastUsedAt: .now, signedOut: false
        )
        #expect(account.picture == picture)
    }

    @Test func aProfileUpdateKeepsTheSignOut() throws {
        try seed(server.issue(family: "A"))
        auth.accounts.markSignedOut(localDeployment)

        updateProfile(auth.accounts, username: "jordan2")

        let account = try #require(auth.accounts.account(for: localDeployment))
        #expect(account.signedOut)
        #expect(account.username == "jordan2")
    }
}

actor Calls {
    var count = 0
    func increment() { count += 1 }
}
