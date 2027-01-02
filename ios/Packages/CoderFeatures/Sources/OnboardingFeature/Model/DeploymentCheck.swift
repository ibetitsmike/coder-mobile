import CoderAuth
import Foundation

/// A deployment that answered and can sign in through the browser.
public struct DeploymentCheckReport: Equatable, Sendable {
    public var address: DeploymentAddress
    /// Build info `version`, for example `v2.34.0`.
    public var version: String

    public init(address: DeploymentAddress, version: String) {
        self.address = address
        self.version = version
    }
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
