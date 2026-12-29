import CoderAuth
import CoderModels
import Foundation

extension ConnectFailure {
    /// Screen 04's state for a failed capability check (docs/03 sections 1,
    /// 2.1 and 2.2, docs/10 screen 04).
    public init(_ failure: AuthFailure, host: String) {
        switch failure {
        case .network(_, let description):
            self = .network(host: host, reason: description)
        case .notCoder:
            self = .notCoder(host: host)
        case .providerDisabled:
            self = .oauthDisabled(host: host)
        case .registrationDisabled:
            self = .registrationDisabled(host: host)
        case .otherAddress(let address):
            self = .otherAddress(host: host, address: address)
        case .versionUnsupported(let version, let minimum):
            self = .versionTooOld(host: host, version: version, minimum: minimum)
        case .rateLimited:
            self = .rateLimited(host: host)
        case .oauth(_, let error):
            self = .unexpected(host: host, detail: error.errorDescription ?? error.error.rawValue)
        case .unexpectedResponse(let status, _):
            self = .unexpected(host: host, detail: "HTTP \(status)")
        case .storage(let detail):
            self = .unexpected(host: host, detail: detail)
        case .cancelled, .denied, .invalidCallback, .sessionExpired:
            self = .unexpected(host: host, detail: String(describing: failure))
        }
    }
}

/// The inline message on screen 03 after the authentication sheet or the
/// code exchange failed (docs/10 screen 05, docs/03 sections 6.3 and 6.4).
public enum SignInFailureMessage {
    /// Nil when the user closed the sheet: that returns to 03 silently.
    public static func message(for failure: AuthFailure, host: String) -> String? {
        switch failure {
        case .cancelled:
            return nil
        case .denied:
            return L10n.string("signin.error.denied")
        case .invalidCallback:
            return L10n.string("signin.error.invalid_callback")
        case .oauth(_, let error) where error.error == .invalidGrant:
            // The code was unknown, expired, already used, or failed PKCE. Only
            // a new authorization can recover (docs/03 section 6.4).
            return L10n.string("signin.error.code_rejected")
        case .oauth(_, let error):
            return L10n.format("signin.error.server", host, error.errorDescription ?? error.error.rawValue)
        case .storage:
            return L10n.string("signin.error.storage")
        case .network, .notCoder, .providerDisabled, .registrationDisabled, .otherAddress, .versionUnsupported,
             .rateLimited, .unexpectedResponse, .sessionExpired:
            return ConnectFailure(failure, host: host).message
        }
    }
}
