import CryptoKit
import Foundation
import Security
import Testing
@testable import CoderAuth

private final class MemoryCopyKeyItems: CopyKeyItems, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    private var error: KeychainSecureStore.KeychainError?

    private func check() throws {
        if let error { throw error }
    }

    func read(_ folder: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        try check()
        return values[folder]
    }

    func write(_ data: Data, folder: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try check()
        values[folder] = data
    }

    func delete(_ folder: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try check()
        values.removeValue(forKey: folder)
    }

    func folders() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        try check()
        return Array(values.keys)
    }

    func setError(_ error: KeychainSecureStore.KeychainError?) {
        lock.lock()
        defer { lock.unlock() }
        self.error = error
    }
}

@Suite(.enabled(if: SecureEnclave.isAvailable))
struct CopyKeyStoreTests {
    @Test func aWrappedKeyOpens() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let dataKey = Data(repeating: 7, count: 32)
        let wrapped = try store.wrap(dataKey, folder: "a")
        #expect(wrapped.range(of: dataKey) == nil)
        #expect(try EnclaveCopyKeyStore(items: items).unwrap(wrapped, folder: "a") == dataKey)
    }

    @Test func anotherFolderDoesNotOpenIt() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let wrapped = try store.wrap(Data(repeating: 7, count: 32), folder: "a")
        let item = try items.read("a")!
        try items.write(item, folder: "b")
        #expect(throws: CopyKeyError.lost) { try store.unwrap(wrapped, folder: "b") }
    }

    @Test func aNewWrappingKeyDoesNotOpenAnOldWrap() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let dataKey = Data(repeating: 7, count: 32)
        let first = try store.wrap(dataKey, folder: "a")
        let second = try store.wrap(dataKey, folder: "a")
        #expect(throws: CopyKeyError.lost) { try store.unwrap(first, folder: "a") }
        #expect(try store.unwrap(second, folder: "a") == dataKey)
    }

    @Test func aMissingItemIsLost() {
        let store = EnclaveCopyKeyStore(items: MemoryCopyKeyItems())
        #expect(throws: CopyKeyError.lost) {
            try store.unwrap(Data(repeating: 0, count: 100), folder: "missing")
        }
    }

    @Test func aChangedItemIsLost() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let wrapped = try store.wrap(Data(repeating: 7, count: 32), folder: "a")
        let item = try items.read("a")!
        for index in 0..<80 {
            var changed = item
            changed[index] ^= 1
            try items.write(changed, folder: "a")
            #expect(throws: CopyKeyError.lost) { try store.unwrap(wrapped, folder: "a") }
        }
    }

    @Test func aShortWrapIsLost() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        _ = try store.wrap(Data(repeating: 7, count: 32), folder: "a")
        for count in [0, 10, 65] {
            #expect(throws: CopyKeyError.lost) {
                try store.unwrap(Data(repeating: 0, count: count), folder: "a")
            }
        }
    }

    @Test func aChangedWrapIsLost() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        var wrapped = try store.wrap(Data(repeating: 7, count: 32), folder: "a")
        wrapped[wrapped.count - 1] ^= 1
        #expect(throws: CopyKeyError.lost) { try store.unwrap(wrapped, folder: "a") }
    }

    @Test func aBlobTheEnclaveRefusesIsLost() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let wrapped = try store.wrap(Data(repeating: 7, count: 32), folder: "a")
        let blob = Data(repeating: 1, count: 143)
        try items.write(Data(SHA256.hash(data: blob)) + blob, folder: "a")
        #expect(throws: CopyKeyError.lost) { try store.unwrap(wrapped, folder: "a") }
    }

    @Test func aFailingKeychainIsUnavailable() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let dataKey = Data(repeating: 7, count: 32)
        let wrapped = try store.wrap(dataKey, folder: "a")
        let original = try items.read("a")!
        items.setError(KeychainSecureStore.KeychainError(status: errSecInteractionNotAllowed))
        #expect(throws: CopyKeyError.unavailable) { try store.unwrap(wrapped, folder: "a") }
        #expect(throws: CopyKeyError.unavailable) { try store.wrap(dataKey, folder: "a") }
        items.setError(nil)
        #expect(try items.read("a") == original)
    }

    @Test func foldersAndDelete() throws {
        let items = MemoryCopyKeyItems()
        let store = EnclaveCopyKeyStore(items: items)
        let firstKey = Data(repeating: 1, count: 32)
        let secondKey = Data(repeating: 2, count: 32)
        _ = try store.wrap(firstKey, folder: "a")
        let second = try store.wrap(secondKey, folder: "b")
        #expect(Set(try store.folders()) == Set(["a", "b"]))
        try store.delete(folder: "a")
        #expect(try store.folders() == ["b"])
        #expect(try items.read("a") == nil)
        #expect(try EnclaveCopyKeyStore(items: items).unwrap(second, folder: "b") == secondKey)
    }
}
