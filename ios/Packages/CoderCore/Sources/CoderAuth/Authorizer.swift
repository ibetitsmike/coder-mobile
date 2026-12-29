import CoderModels
import Foundation

/// Opens the authorization URL in a browser session that shares the user's
/// Coder cookie and returns the callback URL. The app implements it with
/// `ASWebAuthenticationSession`; throw `AuthFailure.cancelled` when the user
/// closes the sheet.
public typealias WebAuthenticationPresenter = @MainActor @Sendable (_ url: URL, _ callbackScheme: String) async throws -> URL

/// One authorization attempt: the URL to open and the secrets to check the
/// callback against. Never persisted.
public struct PendingAuthorization: Sendable {
    public let url: URL
    let state: String
    let pkce: PKCE
    let registration: ClientRegistration

    public init(registration: ClientRegistration, pkce: PKCE = .generate(), state: String = PKCE.randomToken(byteCount: 16)) {
        self.registration = registration
        self.pkce = pkce
        self.state = state
        url = OAuth2Requests.authorizationURL(
            endpoint: registration.endpoints.authorization,
            clientID: registration.clientID,
            redirectURI: registration.redirectURI,
            state: state,
            pkce: pkce
        )
    }

    /// Reads `code` from the callback, or the error the server delivered
    /// there (docs/03 section 2.5).
    public func code(from callback: URL) throws(AuthFailure) -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw .invalidCallback }
        // RFC 9207: the server that answers names itself. Coder does not send
        // it yet. A loopback issuer belongs to a deployment behind a tunnel.
        let issuers = items.filter { $0.name == "iss" }
        if let issuer = issuers.first?.value {
            guard issuers.count == 1, let url = URL(string: issuer),
                  LoopbackHost.contains(url) || DeploymentID(baseURL: url) == DeploymentID(baseURL: registration.endpoints.issuer)
            else { throw .invalidCallback }
        }
        if let error = value("error") {
            let code = OAuth2ErrorCode(rawValue: error)
            if code == .accessDenied { throw .denied }
            throw .oauth(status: nil, error: OAuth2Error(error: code, errorDescription: value("error_description"), errorURI: nil))
        }
        guard let code = value("code"), !code.isEmpty else { throw .invalidCallback }
        return code
    }
}

/// The token endpoint and revocation calls for one registered client.
public struct TokenEndpoint: Sendable {
    private let http: OAuth2HTTP
    private let registration: ClientRegistration
    private let now: @Sendable () -> Date

    public init(http: OAuth2HTTP, registration: ClientRegistration, now: @escaping @Sendable () -> Date = Date.init) {
        self.http = http
        self.registration = registration
        self.now = now
    }

    public func exchange(code: String, pending: PendingAuthorization) async throws(AuthFailure) -> TokenSet {
        let request = OAuth2Requests.codeExchange(
            endpoint: registration.endpoints.token,
            clientID: registration.clientID,
            code: code,
            verifier: pending.pkce.verifier,
            redirectURI: registration.redirectURI
        )
        let response = try await http.decode(OAuth2TokenResponse.self, request)
        return TokenSet(response, receivedAt: now())
    }

    /// Rotates the pair. `invalid_grant` means the refresh token is spent or
    /// expired, so the session is over.
    public func refresh(_ tokens: TokenSet) async throws(AuthFailure) -> TokenSet {
        guard let refreshToken = tokens.refreshToken else { throw .sessionExpired }
        let request = OAuth2Requests.refresh(
            endpoint: registration.endpoints.token,
            clientID: registration.clientID,
            refreshToken: refreshToken
        )
        do {
            let response = try await http.decode(OAuth2TokenResponse.self, request)
            return TokenSet(response, receivedAt: now())
        } catch {
            if case .oauth(_, let oauthError) = error,
               oauthError.error == .invalidGrant || oauthError.error == .invalidClient {
                throw .sessionExpired
            }
            throw error
        }
    }

    /// Revokes the refresh token, which also deletes the access token's API
    /// key; falls back to the access token (docs/03 section 2.8). The server
    /// answers 200 even for unknown tokens.
    public func revoke(_ tokens: TokenSet) async throws(AuthFailure) {
        guard let endpoint = registration.endpoints.revocation else { return }
        let request = OAuth2Requests.revoke(
            endpoint: endpoint,
            clientID: registration.clientID,
            token: tokens.refreshToken ?? tokens.accessToken
        )
        let (data, response) = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw OAuth2HTTP.failure(status: response.statusCode, data: data)
        }
    }
}

/// Runs the browser part of sign-in and the code exchange.
public struct Authorizer: Sendable {
    private let http: OAuth2HTTP

    public init(http: OAuth2HTTP) {
        self.http = http
    }

    public func signIn(
        registration: ClientRegistration,
        present: WebAuthenticationPresenter
    ) async throws(AuthFailure) -> TokenSet {
        let pending = PendingAuthorization(registration: registration)
        let callback: URL
        do {
            callback = try await present(pending.url, OAuth2ClientIdentity.callbackScheme)
        } catch let failure as AuthFailure {
            throw failure
        } catch {
            throw .cancelled
        }
        let code = try pending.code(from: callback)
        return try await TokenEndpoint(http: http, registration: registration).exchange(code: code, pending: pending)
    }
}
