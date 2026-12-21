import CoderAPI
import Foundation

/// Why "Check my agents" has no summary, in words that cannot be taken for
/// the Shortcut itself failing.
public enum AgentsDigestFailure: Error, Equatable, Sendable {
    case signedOut
    /// The built-in demo is open; its chats are not the user's.
    case demo
    case agentsUnavailable
    case offline
    case unreachable(host: String)
    case expired(host: String)
    case other(host: String, detail: String)

    private static let offlineCodes: Set<Int> = [
        URLError.notConnectedToInternet.rawValue,
        URLError.dataNotAllowed.rawValue,
        URLError.internationalRoamingOff.rawValue,
    ]

    /// `host` is the deployment's label as the app shows it.
    public init(_ error: any Error, host: String) {
        switch error as? APIError {
        case .transport(let code, _) where Self.offlineCodes.contains(code):
            self = .offline
        case .transport, .http(502...504, _, _):
            self = .unreachable(host: host)
        case .http(401, _, _), .unauthenticated:
            self = .expired(host: host)
        default:
            self = .other(host: host, detail: errorMessage(error, fallback: error.localizedDescription))
        }
    }

    public var message: String {
        switch self {
        case .signedOut: L10n.string("agents.digest.error.signedOut")
        case .demo: L10n.string("agents.digest.error.demo")
        case .agentsUnavailable: L10n.string("agents.digest.error.agentsUnavailable")
        case .offline: L10n.string("agents.digest.error.offline")
        case .unreachable(let host): L10n.format("agents.digest.error.unreachable", host)
        case .expired(let host): L10n.format("agents.digest.error.expired", host)
        case .other(let host, let detail): L10n.format("agents.digest.error.other", host, detail)
        }
    }
}
