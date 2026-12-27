import Foundation
@testable import CoderAuth

final class FakeCopyKeyStore: CopyKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private let prefix = Data("wrapped:".utf8)
    private var values: [String: Data] = [:]
    var busy = false
    var isLost = false
    var failWrap = false
    var wrapCalls = 0
    var deleted: [String] = []
    var onDelete: (() -> Void)?

    func wrap(_ dataKey: Data, folder: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        wrapCalls += 1
        if busy || failWrap { throw CopyKeyError.unavailable }
        var wrapped = prefix
        wrapped.append(dataKey)
        values[folder] = wrapped
        return wrapped
    }

    func unwrap(_ wrapped: Data, folder: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if busy { throw CopyKeyError.unavailable }
        if isLost { isLost = false; throw CopyKeyError.lost }
        guard wrapped.starts(with: prefix) else { throw CopyKeyError.lost }
        return Data(wrapped.dropFirst(prefix.count))
    }

    func delete(folder: String) throws {
        lock.lock()
        deleted.append(folder)
        values.removeValue(forKey: folder)
        let hook = onDelete
        lock.unlock()
        hook?()
    }

    func folders() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(values.keys)
    }
}

final class SavedCopiesFixture: @unchecked Sendable {
    let root: URL
    let keys = FakeCopyKeyStore()
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1)
    private var locked = false

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("saved-copies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func store(folder: String = "folder", build: String = "1") -> SavedCopies {
        SavedCopies(directory: accountDir(folder), keyStore: keys, build: build,
            isLocked: { [self] in deviceIsLocked() }, now: { [self] in currentDate() })
    }

    @MainActor
    func library(build: String = "1") -> SavedCopiesLibrary {
        SavedCopiesLibrary(root: root, keyStore: keys, build: build,
            isLocked: { [self] in deviceIsLocked() }, now: { [self] in currentDate() })
    }

    func setNow(_ seconds: Double) {
        lock.lock()
        date = Date(timeIntervalSince1970: seconds)
        lock.unlock()
    }

    func setLocked(_ value: Bool) {
        lock.lock()
        locked = value
        lock.unlock()
    }

    func accountDir(_ folder: String = "folder") -> URL { root.appendingPathComponent(folder) }

    func files(_ folder: String = "folder") -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: accountDir(folder), includingPropertiesForKeys: nil)) ?? []
    }

    func dataFiles(_ folder: String = "folder") -> [URL] {
        files(folder).filter { $0.lastPathComponent != "key" && !$0.lastPathComponent.hasPrefix(".") }
    }

    private func currentDate() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    private func deviceIsLocked() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return locked
    }
}

