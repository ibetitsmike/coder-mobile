import CoderAPI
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

    /// Stores a new sign-in's pair and makes its object the live one. "Add
    /// Deployment" or "Sign in again" over a live session retires the old
    /// object without revoking its grant.
    func startSession(
        _ tokens: TokenSet,
        deployment: DeploymentID,
        registration: ClientRegistration,
        onExpired: @escaping @Sendable () async -> Void
    ) async throws(AuthFailure) -> SessionCredentials {
        do { try vault.setTokens(tokens, for: deployment) } catch { throw .storage(String(describing: error)) }
        let session = SessionCredentials(
            deployment: deployment,
            tokens: tokens,
            endpoint: TokenEndpoint(http: OAuth2HTTP(transport: transport), registration: registration),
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
            guard let registration = try? vault.registration(for: deployment),
                  let tokens = try? vault.tokens(for: deployment)
            else { return nil }
            return SessionCredentials(
                deployment: deployment,
                tokens: tokens,
                endpoint: TokenEndpoint(http: OAuth2HTTP(transport: transport), registration: registration),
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
        if let tokens, let registration = try? vault.registration(for: deployment) {
            do {
                try await TokenEndpoint(http: OAuth2HTTP(transport: transport), registration: registration).revoke(tokens)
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
}
