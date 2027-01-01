import Foundation
import Security
import Testing
@testable import CoderAuth

@Suite("Keychain secure store")
struct KeychainSecureStoreTests {
    private let service = "com.coder.ios.tests.\(UUID().uuidString)"
    private let store: KeychainSecureStore

    init() {
        // A unique service per run keeps tests isolated from other keychain
        // users on the machine and makes cleanup complete.
        store = KeychainSecureStore(service: service)
    }

    private func deleteAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }

    private func key(_ name: String, _ item: SecureStoreKey.Item) throws -> SecureStoreKey {
        guard let deployment = DeploymentID(baseURL: URL(string: "https://\(name).keychain-tests.invalid")!) else {
            Issue.record("Could not build a deployment id for \(name)")
            return SecureStoreKey(deployment: DeploymentID(baseURL: URL(string: "https://fallback.keychain-tests.invalid")!)!, item: item)
        }
        return SecureStoreKey(deployment: deployment, item: item)
    }

    @Test("Write then read round trip")
    func roundTrip() throws {
        defer { deleteAll() }
        let key = try key("round-trip", .tokens)
        let payload = Data("access-refresh-pair".utf8)
        try store.write(payload, for: key)
        #expect(try store.read(key) == payload)
    }

    @Test("Overwrite replaces the value")
    func overwrite() throws {
        defer { deleteAll() }
        let key = try key("overwrite", .tokens)
        try store.write(Data("old".utf8), for: key)
        try store.write(Data("new".utf8), for: key)
        #expect(try store.read(key) == Data("new".utf8))
    }

    @Test("Delete then read is nil")
    func deleteThenRead() throws {
        defer { deleteAll() }
        let key = try key("delete-then-read", .clientRegistration)
        try store.write(Data("registration".utf8), for: key)
        try store.delete(key)
        #expect(try store.read(key) == nil)
    }

    @Test("Lists its own items")
    func list() throws {
        defer { deleteAll() }
        #expect(try store.keys().isEmpty)
        let keys = [try key("one", .tokens), try key("one", .clientRegistration), try key("two", .tokens)]
        for key in keys { try store.write(Data("value".utf8), for: key) }
        #expect(Set(try store.keys()) == Set(keys))
        #expect(try KeychainSecureStore(service: service + ".other").keys().isEmpty)
    }

    @Test("Delete of a missing item does not throw")
    func deleteMissing() throws {
        defer { deleteAll() }
        let key = try key("missing", .tokens)
        try store.delete(key)
    }

    @Test("Two keys with different items do not collide")
    func noCollision() throws {
        defer { deleteAll() }
        let first = try key("first", .tokens)
        let second = try key("second", .clientRegistration)
        try store.write(Data("a".utf8), for: first)
        try store.write(Data("b".utf8), for: second)
        #expect(try store.read(first) == Data("a".utf8))
        #expect(try store.read(second) == Data("b".utf8))
        try store.delete(first)
        #expect(try store.read(second) == Data("b".utf8))
    }
}