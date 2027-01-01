import CoderAPI
import CoderAuth
import Foundation
import Testing
@testable import CoderApp

private struct Unreachable: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

@MainActor
struct OldSignInTests {
    @Test(arguments: [true, false])
    func aSignInOfAnEarlierInstallGoesOnceTheAppIsInFront(_ removes: Bool) throws {
        let suite = "old-sign-in-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: Unreachable())
        let deployment = try #require(DeploymentID(baseURL: URL(string: "https://old.example.test")!))
        let tokens = TokenSet(pasted: "old")
        try auth.vault.setTokens(tokens, for: deployment)
        let app = AppModel(auth: auth, defaults: defaults, removesOldSignIns: removes)
        #expect(try auth.vault.tokens(for: deployment) == tokens)
        app.cameToFront()
        #expect(try auth.vault.tokens(for: deployment) == (removes ? nil : tokens))

        // A sign-in can be on its way from now on.
        try auth.vault.setTokens(tokens, for: deployment)
        app.cameToFront()
        #expect(try auth.vault.tokens(for: deployment) == tokens)
    }
}
