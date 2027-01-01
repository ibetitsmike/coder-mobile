import Foundation

/// A deployment signed in on this device. Not secret: tokens live in the
/// Keychain. Feeds the "Recent" list (docs/10 screen 02) and the account
/// switcher.
public struct SavedAccount: Codable, Hashable, Sendable, Identifiable {
    public var deployment: DeploymentID
    public var userID: String
    public var username: String
    public var name: String
    public var avatarURL: URL?
    public var lastUsedAt: Date
    /// True after sign out or an expired session; the client registration is kept.
    public var signedOut: Bool

    public var id: DeploymentID { deployment }

    /// `avatarURL` against the account's own deployment, as the switcher
    /// also draws accounts of the others.
    public var picture: String? {
        avatarURL.flatMap { URL(string: $0.relativeString, relativeTo: deployment.baseURL)?.absoluteString }
    }

    public init(
        deployment: DeploymentID,
        userID: String,
        username: String,
        name: String,
        avatarURL: URL?,
        lastUsedAt: Date,
        signedOut: Bool
    ) {
        self.deployment = deployment
        self.userID = userID
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
        self.lastUsedAt = lastUsedAt
        self.signedOut = signedOut
    }
}

/// Saved accounts and the current one, in `UserDefaults`.
public final class AccountDirectory: @unchecked Sendable {
    // UserDefaults is thread safe; the lock keeps read-modify-write atomic.
    private let defaults: UserDefaults
    private let lock = NSLock()
    private static let accountsKey = "coder.accounts.v1"
    private static let currentKey = "coder.accounts.current"
    private static let cleanInstallKey = "coder.accounts.cleanInstall"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Most recently used first.
    public var accounts: [SavedAccount] {
        lock.withLock { load() }.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    /// Nothing of an earlier install is left. It goes with the app, unlike the Keychain.
    var isInstallClean: Bool {
        get { defaults.bool(forKey: Self.cleanInstallKey) }
        set { defaults.set(newValue, forKey: Self.cleanInstallKey) }
    }

    /// Throws where `accounts` is empty because the stored list cannot be read.
    func listedDeployments() throws -> Set<DeploymentID> {
        try lock.withLock {
            guard let stored = defaults.object(forKey: Self.accountsKey) else { return [] }
            guard let data = stored as? Data else { throw CocoaError(.coderReadCorrupt) }
            return Set(try JSONDecoder().decode([SavedAccount].self, from: data).map(\.deployment))
        }
    }

    public var current: SavedAccount? {
        lock.withLock {
            guard let raw = defaults.string(forKey: Self.currentKey) else { return nil }
            return load().first { $0.deployment.rawValue == raw }
        }
    }

    public func account(for deployment: DeploymentID) -> SavedAccount? {
        lock.withLock { load().first { $0.deployment == deployment } }
    }

    public func setCurrent(_ deployment: DeploymentID?) {
        lock.withLock { defaults.set(deployment?.rawValue, forKey: Self.currentKey) }
    }

    public func upsert(_ account: SavedAccount) {
        lock.withLock {
            var all = load().filter { $0.deployment != account.deployment }
            all.append(account)
            save(all)
        }
    }

    /// The profile fields only, so a sign-out or expiry that landed while the
    /// profile loaded keeps its `signedOut`.
    public func updateProfile(of deployment: DeploymentID, username: String, name: String, avatarURL: URL?) {
        lock.withLock {
            var all = load()
            guard let index = all.firstIndex(where: { $0.deployment == deployment }) else { return }
            all[index].username = username
            all[index].name = name
            all[index].avatarURL = avatarURL
            save(all)
        }
    }

    public func markSignedOut(_ deployment: DeploymentID, at date: Date = .now) {
        lock.withLock {
            var all = load()
            guard let index = all.firstIndex(where: { $0.deployment == deployment }) else { return }
            all[index].signedOut = true
            all[index].lastUsedAt = date
            save(all)
            if defaults.string(forKey: Self.currentKey) == deployment.rawValue {
                defaults.removeObject(forKey: Self.currentKey)
            }
        }
    }

    public func remove(_ deployment: DeploymentID) {
        lock.withLock {
            save(load().filter { $0.deployment != deployment })
            if defaults.string(forKey: Self.currentKey) == deployment.rawValue {
                defaults.removeObject(forKey: Self.currentKey)
            }
        }
    }

    private func load() -> [SavedAccount] {
        guard let data = defaults.data(forKey: Self.accountsKey) else { return [] }
        return (try? JSONDecoder().decode([SavedAccount].self, from: data)) ?? []
    }

    private func save(_ accounts: [SavedAccount]) {
        defaults.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey)
    }
}
