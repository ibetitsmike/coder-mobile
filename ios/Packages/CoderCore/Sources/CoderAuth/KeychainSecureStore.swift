import Foundation
import Security

/// The Keychain-backed `SecureStore`. Each item is a generic password keyed by
/// service plus `SecureStoreKey.account`, accessible after first unlock on this
/// device only and never synced (docs/02, Authentication and secrets).
public struct KeychainSecureStore: SecureStore {
    /// A raw Security framework status that is neither success nor
    /// `errSecItemNotFound` (the latter is a missing item, not a failure).
    public struct KeychainError: Error, Equatable, Sendable {
        public let status: OSStatus

        public init(status: OSStatus) {
            self.status = status
        }
    }

    private let service: String

    public init(service: String = "com.coder.ios.auth") {
        self.service = service
    }

    private func itemQuery(_ key: SecureStoreKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.account,
        ]
    }

    public func read(_ key: SecureStoreKey) throws -> Data? {
        var query = itemQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
        return result as? Data
    }

    public func write(_ data: Data, for key: SecureStoreKey) throws {
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(itemQuery(key) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = itemQuery(key)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
    }

    public func delete(_ key: SecureStoreKey) throws {
        let status = SecItemDelete(itemQuery(key) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainError(status: status)
        }
    }

    public func keys() throws -> [SecureStoreKey] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
        let items = result as? [[String: Any]] ?? []
        return items.compactMap { ($0[kSecAttrAccount as String] as? String).flatMap(SecureStoreKey.init(account:)) }
    }
}