import CoderAuth
import Foundation

/// What screen 03 Deployment found shows (docs/10): the deployment tile and
/// one row per capability check.
public struct DeploymentCheckReport: Equatable, Sendable {
    public enum RowState: Equatable, Sendable {
        case pending
        case passed
        case failed
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable {
            case reachable
            case versionSupported
            case oauthEnabled
        }

        public var kind: Kind
        public var state: RowState
        /// Trailing metadata: the round-trip time ("84 ms") or "PKCE".
        public var detail: String?

        public var id: Kind { kind }

        public init(kind: Kind, state: RowState, detail: String? = nil) {
            self.kind = kind
            self.state = state
            self.detail = detail
        }
    }

    public var address: DeploymentAddress
    /// Build info `version`, for example `v2.34.0`. Nil until build info loads.
    public var version: String?
    /// True for an `https` connection that passed system trust evaluation.
    public var tlsVerified: Bool
    public var rows: [Row]

    public init(address: DeploymentAddress, version: String?, tlsVerified: Bool, rows: [Row]) {
        self.address = address
        self.version = version
        self.tlsVerified = tlsVerified
        self.rows = rows
    }

    /// Sign-in is offered only when every check passed.
    public var canSignIn: Bool { rows.allSatisfy { $0.state == .passed } }
}

/// The signed-in user shown on screen 06 (from `GET /api/v2/users/me`).
public struct SignedInIdentity: Equatable, Sendable {
    /// `name`, which may be empty; the view falls back to `username`.
    public var name: String
    public var username: String
    public var avatarURL: URL?
    public var host: String

    public init(name: String, username: String, avatarURL: URL?, host: String) {
        self.name = name
        self.username = username
        self.avatarURL = avatarURL
        self.host = host
    }

    public var displayName: String { name.isEmpty ? username : name }
}

extension DeploymentCheckReport {
    /// Every row passed: the probe throws on the first failed check.
    public init(_ capabilities: DeploymentCapabilities, address: DeploymentAddress) {
        let milliseconds = Int((capabilities.roundTrip / .milliseconds(1)).rounded())
        self.init(
            address: address,
            version: capabilities.buildInfo.version,
            tlsVerified: capabilities.tlsVerified,
            rows: [
                Row(kind: .reachable, state: .passed, detail: L10n.format("found.row.reachable.rtt", milliseconds)),
                Row(kind: .versionSupported, state: .passed),
                Row(kind: .oauthEnabled, state: .passed, detail: "PKCE"),
            ]
        )
    }
}
