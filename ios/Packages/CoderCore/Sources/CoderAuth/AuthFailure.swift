import CoderModels
import Foundation

/// Why discovery, registration, sign-in, refresh or revocation failed. Each
/// case maps to a screen state (docs/10 screens 03 and 04, docs/03 section 6).
public enum AuthFailure: Error, Equatable, Sendable {
    /// DNS, timeout, TLS or another transport error.
    case network(code: Int, description: String)
    /// Build info did not load or parse: not a Coder deployment.
    case notCoder
    /// `oauth2_provider` is false or the metadata route returns 404.
    case providerDisabled
    /// No `registration_endpoint`, or registration answered 403.
    case registrationDisabled
    /// The deployment signs in at `address`, which is not the one the user
    /// entered. Only the user can tell whether it is theirs (DECISIONS P121).
    case otherAddress(String)
    case versionUnsupported(version: String, minimum: String)
    /// HTTP 429 `temporarily_unavailable` (60 requests per minute).
    case rateLimited
    /// The user closed the authentication sheet.
    case cancelled
    /// The user chose Cancel on the consent page (`access_denied`).
    case denied
    /// The callback did not carry our `state` or a `code`.
    case invalidCallback
    /// An OAuth2-shaped error from the callback or an endpoint.
    case oauth(status: Int?, error: OAuth2Error)
    /// A response that is neither success nor OAuth2-shaped.
    case unexpectedResponse(status: Int, body: String?)
    /// The refresh token was rejected: the user must sign in again.
    case sessionExpired
    /// Reading or writing the Keychain failed.
    case storage(String)
}

/// The last request and its outcome, for the diagnostics line and the
/// "Copy diagnostics" block (docs/02, Observability).
public struct AuthRequestRecord: Equatable, Sendable {
    public var method: String
    public var path: String
    /// HTTP status, or nil for a transport failure.
    public var status: Int?
    /// The transport error name or the OAuth2 `error` code.
    public var detail: String?

    public init(method: String, path: String, status: Int?, detail: String?) {
        self.method = method
        self.path = path
        self.status = status
        self.detail = detail
    }

    /// `GET /.well-known/oauth-authorization-server · 404`.
    public var summary: String {
        let result = [status.map(String.init), detail].compactMap { $0 }.joined(separator: " ")
        return "\(method) \(path) · \(result.isEmpty ? "?" : result)"
    }
}
