import Foundation

/// Why the capability check failed (docs/10 screen 04, docs/03 sections 1 and 2).
public enum ConnectFailure: Equatable, Sendable {
    /// DNS failure, timeout or TLS error. `reason` is the system's description.
    case network(host: String, reason: String)
    /// Reached a server that is not Coder, or build info did not parse.
    case notCoder(host: String)
    /// Coder reached, but the OAuth2 provider is off (metadata returns 404).
    case oauthDisabled(host: String)
    /// OAuth2 on, but dynamic client registration is refused (403) or not advertised.
    case registrationDisabled(host: String)
    /// The deployment signs in at another address than the one entered.
    case otherAddress(host: String, address: String)
    /// The deployment is older than the app supports.
    case versionTooOld(host: String, version: String, minimum: String)
    /// HTTP 429 `temporarily_unavailable`: more than 60 OAuth2 requests a minute.
    case rateLimited(host: String)
    /// Any other answer, for example a 500 `server_error` from registration.
    /// `detail` is the server's own description when it sent one.
    case unexpected(host: String, detail: String)

    public var message: String {
        switch self {
        case .network(let host, let reason):
            L10n.format("connect.error.network", host, reason)
        case .notCoder(let host):
            L10n.format("connect.error.not_coder", host)
        case .oauthDisabled(let host):
            L10n.format("connect.error.oauth_disabled", host)
        case .registrationDisabled(let host):
            L10n.format("connect.error.registration_disabled", host)
        case .otherAddress(let host, let address):
            L10n.format("connect.error.other_address", host, address)
        case .versionTooOld(let host, let version, let minimum):
            L10n.format("connect.error.version", host, version, minimum)
        case .rateLimited(let host):
            L10n.format("connect.error.rate_limited", host)
        case .unexpected(let host, let detail):
            L10n.format("connect.error.unexpected", host, detail)
        }
    }

    /// The "What to check" rows, with this failure's leading advice first.
    public var advice: [Advice] {
        let leading: Advice
        switch self {
        case .network: leading = .vpn
        case .notCoder, .otherAddress: leading = .address
        case .oauthDisabled: leading = .administrator(.oauthProvider)
        case .registrationDisabled: leading = .administrator(.clientRegistration)
        case .versionTooOld: leading = .administrator(.upgrade)
        case .rateLimited, .unexpected: leading = .administrator(.general)
        }
        let defaults: [Advice] = [.vpn, .address, .administrator(.general)]
        return [leading] + defaults.filter { !$0.isSameRow(as: leading) }
    }

    public enum Advice: Equatable, Sendable {
        case vpn
        case address
        case administrator(AdminTopic)

        public var systemImage: String {
            switch self {
            case .vpn: "shield"
            case .address: "pencil"
            case .administrator: "person"
            }
        }

        public var title: String {
            switch self {
            case .vpn: L10n.string("connect.advice.vpn.title")
            case .address: L10n.string("connect.advice.address.title")
            case .administrator: L10n.string("connect.advice.admin.title")
            }
        }

        public var detail: String {
            switch self {
            case .vpn: L10n.string("connect.advice.vpn.detail")
            case .address: L10n.string("connect.advice.address.detail")
            case .administrator(.general): L10n.string("connect.advice.admin.general")
            case .administrator(.oauthProvider): L10n.string("connect.advice.admin.oauth")
            case .administrator(.clientRegistration): L10n.string("connect.advice.admin.registration")
            case .administrator(.upgrade): L10n.string("connect.advice.admin.upgrade")
            }
        }

        func isSameRow(as other: Advice) -> Bool {
            switch (self, other) {
            case (.vpn, .vpn), (.address, .address), (.administrator, .administrator): true
            default: false
            }
        }
    }

    public enum AdminTopic: Equatable, Sendable {
        case general
        case oauthProvider
        case clientRegistration
        case upgrade
    }
}
