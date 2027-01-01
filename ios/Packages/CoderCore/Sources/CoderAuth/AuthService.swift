import CoderAPI
import CoderModels
import Foundation

/// The app-facing entry point for everything in docs/03: capability check,
/// sign-in, restoring a saved session, and sign out with revocation.
public struct AuthService: Sendable {
    public let vault: CredentialVault
    public let accounts: AccountDirectory
    public let sessions = SessionRegistry()
    private let transport: any HTTPTransport

    public init(store: any SecureStore, accounts: AccountDirectory, transport: any HTTPTransport = URLSessionTransport()) {
        vault = CredentialVault(store: store)
        self.accounts = accounts
        self.transport = transport
    }

    /// A fresh probe per check so its diagnostics describe that check only.
    public func makeProbe() -> DeploymentProbe {
        DeploymentProbe(http: OAuth2HTTP(transport: transport), vault: vault)
    }

    /// Runs the browser sign-in and stores the tokens. The caller then loads
    /// the user and records the account.
    public func signIn(
        _ capabilities: DeploymentCapabilities,
        present: WebAuthenticationPresenter,
        onExpired: @escaping @Sendable () async -> Void = {}
    ) async throws(AuthFailure) -> SessionCredentials {
        let http = OAuth2HTTP(transport: transport)
        let tokens = try await Authorizer(http: http).signIn(registration: capabilities.registration, present: present)
        return try await startSession(tokens, deployment: capabilities.deployment, registration: capabilities.registration, onExpired: onExpired)
    }

    /// The user a pasted token belongs to. Stores nothing, so a token the
    /// server rejects leaves a live session to the deployment alone.
    public func user(ofPastedToken token: String, on deployment: DeploymentID) async throws(APIError) -> User {
        let client = APIClient(baseURL: deployment.baseURL, credentials: PastedToken(token: token), transport: transport)
        return try await client.send(API.getAuthenticatedUser())
    }

    /// Stores a pasted token that `user(ofPastedToken:on:)` accepted and
    /// starts its session (DECISIONS O18).
    public func signIn(
        pastedToken token: String,
        on deployment: DeploymentID,
        onExpired: @escaping @Sendable () async -> Void = {}
    ) async throws(AuthFailure) -> SessionCredentials {
        try await startSession(TokenSet(pasted: token), deployment: deployment, registration: nil, onExpired: onExpired)
    }

    /// Stores a new sign-in's pair and makes its object the live one. "Add
    /// Deployment" or "Sign in again" over a live session retires the old
    /// object without revoking its grant.
    func startSession(
        _ tokens: TokenSet,
        deployment: DeploymentID,
        registration: ClientRegistration?,
        onExpired: @escaping @Sendable () async -> Void
    ) async throws(AuthFailure) -> SessionCredentials {
        do { try vault.setTokens(tokens, for: deployment) } catch { throw .storage(String(describing: error)) }
        let session = SessionCredentials(
            deployment: deployment,
            tokens: tokens,
            endpoint: registration.map(tokenEndpoint),
            vault: vault,
            registry: sessions,
            onExpired: onExpired
        )
        await sessions.register(session)?.retire()
        return session
    }

    /// The deployment's live session, else the stored one, or nil when
    /// signed out. A live session keeps the `onExpired` it was made with.
    public func restore(
        _ deployment: DeploymentID,
        onExpired: @escaping @Sendable () async -> Void = {}
    ) -> SessionCredentials? {
        sessions.session(for: deployment) {
            guard let tokens = try? vault.tokens(for: deployment) else { return nil }
            let registration = tokens.isPasted ? nil : try? vault.registration(for: deployment)
            guard tokens.isPasted || registration != nil else { return nil }
            return SessionCredentials(
                deployment: deployment,
                tokens: tokens,
                endpoint: registration.map(tokenEndpoint),
                vault: vault,
                registry: sessions,
                onExpired: onExpired
            )
        }
    }

    /// The API client for a session.
    public func apiClient(for session: SessionCredentials) -> APIClient {
        APIClient(baseURL: session.deployment.baseURL, credentials: session, transport: transport)
    }

    /// Revokes the token on the server, then deletes it locally (docs/02).
    /// Local deletion happens even when revocation fails; the result says
    /// whether the server confirmed it. A live session is ended first and
    /// its in-memory pair revoked: the Keychain copy is spent while a
    /// refresh is in flight.
    @discardableResult
    public func signOut(_ deployment: DeploymentID) async -> Result<Void, AuthFailure> {
        var result: Result<Void, AuthFailure> = .success(())
        let tokens: TokenSet?
        if let live = sessions.session(for: deployment), sessions.unregister(live) {
            tokens = await live.end()
        } else {
            tokens = try? vault.tokens(for: deployment)
        }
        if let tokens {
            do {
                try await revoke(tokens, of: deployment, registration: try? vault.registration(for: deployment))
            } catch {
                result = .failure(error)
            }
        }
        // No other session's pair can be stored: the live one is out of the
        // registry, and the app takes no sign-in while a sign-out runs.
        try? vault.setTokens(nil, for: deployment)
        accounts.markSignedOut(deployment)
        return result
    }

    /// The deployment leaves the list, and its app registration goes, which a sign-out keeps.
    /// A session it still has ends at once on the phone. The task, which nothing has to wait for,
    /// revokes it on the server.
    @discardableResult
    public func remove(_ deployment: DeploymentID) -> Task<Void, Never> {
        let live = sessions.session(for: deployment).flatMap { sessions.unregister($0) ? $0 : nil }
        let stored = try? vault.tokens(for: deployment)
        let registration = try? vault.registration(for: deployment)
        try? vault.setTokens(nil, for: deployment)
        try? vault.setRegistration(nil, for: deployment)
        accounts.remove(deployment)
        return Task {
            guard let tokens = await live?.end() ?? stored else { return }
            try? await revoke(tokens, of: deployment, registration: registration)
        }
    }

    private func revoke(
        _ tokens: TokenSet, of deployment: DeploymentID, registration: ClientRegistration?
    ) async throws(AuthFailure) {
        if tokens.isPasted {
            try await logOut(tokens, deployment)
        } else if let registration {
            try await tokenEndpoint(registration).revoke(tokens)
        }
    }

    private func tokenEndpoint(_ registration: ClientRegistration) -> TokenEndpoint {
        TokenEndpoint(http: OAuth2HTTP(transport: transport), registration: registration)
    }

    /// Deletes a pasted token on the server, as `coder logout` does. A 401
    /// means that it was already gone.
    private func logOut(_ tokens: TokenSet, _ deployment: DeploymentID) async throws(AuthFailure) {
        var request = URLRequest(url: deployment.baseURL.appending(path: "/api/v2/users/logout"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await OAuth2HTTP(transport: transport).send(request)
        guard (200..<300).contains(response.statusCode) || response.statusCode == 401 else {
            throw OAuth2HTTP.failure(status: response.statusCode, data: data)
        }
    }
}

/// Session tokens as the user pastes them.
public enum SessionToken {
    /// The page that creates and shows a token, the one `coder login` opens.
    public static func pageURL(on deployment: DeploymentID) -> URL {
        deployment.baseURL.appending(path: "/cli-auth")
    }

    /// The token without the space and line breaks a copy can bring along.
    /// Nil for text that cannot be one and does not fit in a header.
    public static func parse(_ text: String) -> String? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
        return token
    }
}

private struct PastedToken: CredentialProvider {
    let token: String

    func accessToken() -> String { token }
    func refreshedToken(after failedToken: String) throws -> String { throw AuthFailure.sessionExpired }
}
