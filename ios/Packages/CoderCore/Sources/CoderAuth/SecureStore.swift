import Foundation

/// Where one secret item lives: a deployment and the item kind.
public struct SecureStoreKey: Hashable, Sendable {
    public enum Item: String, Sendable, CaseIterable {
        /// The OAuth2 client this install registered (docs/03 section 2.2).
        case clientRegistration = "client-registration"
        /// The access and refresh token pair.
        case tokens
    }

    /// `DeploymentID.rawValue`.
    public var deployment: String
    public var item: Item

    public init(deployment: DeploymentID, item: Item) {
        self.deployment = deployment.rawValue
        self.item = item
    }

    init?(account: String) {
        let parts = account.split(separator: "#")
        guard parts.count == 2, let item = Item(rawValue: String(parts[1])) else { return nil }
        deployment = String(parts[0])
        self.item = item
    }

    /// The Keychain account attribute.
    public var account: String { "\(deployment)#\(item.rawValue)" }
}

/// Secret storage. `KeychainSecureStore` is the real one: items use
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and never sync
/// (docs/02, Authentication and secrets).
public protocol SecureStore: Sendable {
    func read(_ key: SecureStoreKey) throws -> Data?
    func write(_ data: Data, for key: SecureStoreKey) throws
    func delete(_ key: SecureStoreKey) throws
    /// Every item in the store, also those of an earlier install.
    func keys() throws -> [SecureStoreKey]
}
