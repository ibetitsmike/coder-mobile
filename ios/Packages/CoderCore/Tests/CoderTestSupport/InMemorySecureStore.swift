import CoderAuth
import Foundation

/// A process-local `SecureStore`.
public final class InMemorySecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SecureStoreKey: Data] = [:]

    public init() {}

    public func read(_ key: SecureStoreKey) throws -> Data? {
        lock.withLock { items[key] }
    }

    public func write(_ data: Data, for key: SecureStoreKey) throws {
        lock.withLock { items[key] = data }
    }

    public func delete(_ key: SecureStoreKey) throws {
        _ = lock.withLock { items.removeValue(forKey: key) }
    }

    public func keys() throws -> [SecureStoreKey] {
        lock.withLock { Array(items.keys) }
    }
}
