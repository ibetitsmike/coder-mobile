import Foundation
import Security

public protocol CopyKeyItems: Sendable {
    func read(_ folder: String) throws -> Data?
    func write(_ data: Data, folder: String) throws
    func delete(_ folder: String) throws
    func folders() throws -> [String]
}

public struct KeychainCopyKeyItems: CopyKeyItems {
    private let service: String
    public init(service: String = "com.coder.ios.copies") { self.service = service }

    private func query(_ folder: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: folder]
    }

    public func read(_ folder: String) throws -> Data? {
        var query = self.query(folder)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainSecureStore.KeychainError(status: status) }
        return result as? Data
    }

    public func write(_ data: Data, folder: String) throws {
        try delete(folder)
        var query = self.query(folder)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainSecureStore.KeychainError(status: status) }
    }

    public func delete(_ folder: String) throws {
        let status = SecItemDelete(query(folder) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainSecureStore.KeychainError(status: status)
        }
    }

    public func folders() throws -> [String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainSecureStore.KeychainError(status: status) }
        let attributes = result as? [[String: Any]] ?? []
        return attributes.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}
