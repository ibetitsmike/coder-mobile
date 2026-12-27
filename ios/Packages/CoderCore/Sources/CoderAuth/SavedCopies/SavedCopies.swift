import CryptoKit
import Darwin
import Foundation
import Synchronization

public struct SavedCopy: Equatable, Sendable {
    public let data: Data
    public let confirmedAt: Date
    public let build: String
}

/// The encrypted copies belonging to one account.
public actor SavedCopies {
    static let maxFiles = 100
    static let maxBytes = 50 * 1024 * 1024
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    private nonisolated let state = Mutex((
        isOpen: false, isFinal: false, opens: 0, isUnavailable: false,
        waiters: [UUID: CheckedContinuation<Void, Never>]()
    ))
    private let directory: URL
    private let keyStore: any CopyKeyStore
    public nonisolated let build: String
    private let isLocked: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let folder: String
    // A new sign-in must not have its files deleted by the old session.
    private let predecessor: Task<Void, Never>?
    private var dataKey: SymmetricKey?
    private var triedOpen = 0
    private var undeleted: Set<String> = []

    public init(directory: URL, keyStore: any CopyKeyStore, build: String,
        isLocked: @escaping @Sendable () -> Bool, now: @escaping @Sendable () -> Date = { .now },
        after predecessor: Task<Void, Never>? = nil) {
        self.directory = directory
        self.keyStore = keyStore
        self.build = build
        self.isLocked = isLocked
        self.now = now
        self.predecessor = predecessor
        folder = directory.lastPathComponent
    }

    /// Waits until the store may be read: at a cold start it opens only after the cleanup, and with the app lock only after the unlock.
    public nonisolated func opened() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { value -> Bool in
                    if value.isOpen || value.isFinal || Task.isCancelled { return true }
                    value.waiters[id] = continuation
                    return false
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            state.withLock { $0.waiters.removeValue(forKey: id) }?.resume()
        }
    }

    public nonisolated func open() {
        let waiters = state.withLock { value -> [CheckedContinuation<Void, Never>] in
            guard !value.isFinal else { return [] }
            value.isOpen = true
            value.opens += 1
            value.isUnavailable = false
            let pending = Array(value.waiters.values)
            value.waiters.removeAll()
            return pending
        }
        for waiter in waiters { waiter.resume() }
    }

    @discardableResult
    public nonisolated func close() -> Task<Void, Never> {
        state.withLock { $0.isOpen = false }
        return Task { await self.finishClose() }
    }

    private func finishClose() {
        state.withLock { value in
            if !value.isOpen { dataKey = nil }
        }
    }

    @discardableResult
    public nonisolated func deleteAll(isFinal: Bool) -> Task<Void, Never> {
        let waiters = state.withLock { value -> [CheckedContinuation<Void, Never>] in
            value.isOpen = false
            if isFinal { value.isFinal = true }
            let pending = Array(value.waiters.values)
            value.waiters.removeAll()
            return pending
        }
        // A chat that waits must load from the server instead.
        for waiter in waiters { waiter.resume() }
        // Final deletion is permanent because an ended session is still on screen and would save its chat again.
        return Task {
            await predecessor?.value
            await self.finishDelete()
        }
    }

    private func finishDelete() {
        deleteEverything()
        triedOpen = 0
    }

    public nonisolated var isUnavailable: Bool {
        state.withLock { $0.isUnavailable }
    }

    public nonisolated func read(_ name: String) async -> SavedCopy? {
        await predecessor?.value
        return await readCopy(name)
    }

    @discardableResult
    public nonisolated func write(_ name: String, _ data: Data, confirmedAt: Date? = nil,
        build: String? = nil) async -> Bool {
        await predecessor?.value
        return await writeStoredCopy(name, data, confirmedAt: confirmedAt, build: build)
    }

    private func writeStoredCopy(_ name: String, _ data: Data, confirmedAt: Date?, build: String?) -> Bool {
        guard ready(), let key = dataKey else { return false }
        let timestamp = now()
        let build = Data((build ?? self.build).utf8)
        let header = bigEndian(UInt32(1)) + bigEndian(Int64(((confirmedAt ?? timestamp).timeIntervalSince1970 * 1000).rounded())) + bigEndian(UInt16(build.count)) + build
        let url = fileURL(name, key: key)
        do {
            let box = try AES.GCM.seal(data, using: key, authenticating: additionalData(name, header: header))
            let output = header + box.combined!
            try writeFile(output, to: url)
            try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: url.path)
            pruneCopies()
            return true
        } catch {
            return false
        }
    }

    public nonisolated func kept(_ names: Set<String>) async -> Set<String> {
        await predecessor?.value
        return await keptCopies(names)
    }

    private func keptCopies(_ names: Set<String>) -> Set<String> {
        guard ready(), let key = dataKey else { return [] }
        return Set(names.filter { (try? fileURL($0, key: key).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true })
    }

    public nonisolated func delete(_ name: String) async {
        await predecessor?.value
        await deleteCopy(name)
    }

    private func deleteCopy(_ name: String) {
        guard ready(), let key = dataKey else {
            state.withLock { value in
                if !value.isFinal { undeleted.insert(name) }
            }
            return
        }
        try? FileManager.default.removeItem(at: fileURL(name, key: key))
    }

    public nonisolated func prune() async {
        await predecessor?.value
        await pruneCopies()
    }

    private func pruneCopies() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var entries: [(url: URL, confirmedAt: Date, size: Int, modificationDate: Date)] = urls.filter { url in
            url.lastPathComponent != "key" && !url.lastPathComponent.hasPrefix(".")
                && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.compactMap { url -> (url: URL, confirmedAt: Date, size: Int, modificationDate: Date)? in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            let bytes = handle.readData(ofLength: 14)
            try? handle.close()
            guard bytes.count == 14 else { return nil }
            if readBigEndian(UInt32.self, from: bytes, at: 0) != 1 {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            let confirmed = Int64(bitPattern: readBigEndian(UInt64.self, from: bytes, at: 4))
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize, let modificationDate = values.contentModificationDate else { return nil }
            return (url: url, confirmedAt: Date(timeIntervalSince1970: Double(confirmed) / 1000), size: size, modificationDate: modificationDate)
        }
        let cutoff = now().addingTimeInterval(-Self.maxAge)
        entries.removeAll { entry in
            guard entry.confirmedAt <= cutoff else { return false }
            try? FileManager.default.removeItem(at: entry.url)
            return true
        }
        var count = entries.count
        var bytes = entries.reduce(0) { $0 + $1.size }
        for entry in entries.sorted(by: { $0.modificationDate < $1.modificationDate }) {
            guard count > Self.maxFiles || bytes > Self.maxBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            count -= 1
            bytes -= entry.size
        }
    }

    private func ready() -> Bool {
        guard state.withLock({ $0.isOpen && !$0.isFinal }) else { return false }
        let opens = state.withLock { $0.opens }
        if dataKey == nil && triedOpen != opens {
            triedOpen = opens
            openKey()
        }
        guard let key = dataKey else { return false }
        for name in undeleted {
            try? FileManager.default.removeItem(at: fileURL(name, key: key))
        }
        undeleted.removeAll()
        return true
    }

    private func openKey() {
        if isLocked() { return }
        let manager = FileManager.default
        var entries: [URL]
        do {
            entries = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoSuchFileError {
                entries = []
            } else {
                markUnavailable()
                return
            }
        }
        entries.filter { $0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent.hasSuffix(".tmp") }
            .forEach { try? manager.removeItem(at: $0) }
        entries.removeAll { $0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent.hasSuffix(".tmp") }
        guard entries.contains(where: { $0.lastPathComponent == "key" }) else {
            if entries.contains(where: { $0.lastPathComponent != "key" }) { deleteEverything() }
            createKey()
            return
        }
        let wrapped: Data
        do {
            wrapped = try Data(contentsOf: directory.appendingPathComponent("key"))
        } catch {
            markUnavailable()
            return
        }
        do {
            let raw = try keyStore.unwrap(wrapped, folder: folder)
            guard raw.count == 32 else { throw CopyKeyError.lost }
            dataKey = SymmetricKey(data: raw)
            state.withLock { $0.isUnavailable = false }
            pruneCopies()
        } catch CopyKeyError.lost {
            if isLocked() { return }
            deleteEverything()
            createKey()
        } catch {
            markUnavailable()
        }
    }

    private func createKey() {
        let key = SymmetricKey(size: .bits256)
        do {
            let raw = key.withUnsafeBytes { Data($0) }
            let wrapped = try keyStore.wrap(raw, folder: folder)
            try writeFile(wrapped, to: directory.appendingPathComponent("key"))
            dataKey = key
            state.withLock { $0.isUnavailable = false }
            pruneCopies()
        } catch {
            dataKey = nil
            try? keyStore.delete(folder: folder)
            markUnavailable()
        }
    }

    private func markUnavailable() {
        if !isLocked() { state.withLock { $0.isUnavailable = true } }
    }

    private func deleteEverything() {
        dataKey = nil
        undeleted.removeAll()
        try? keyStore.delete(folder: folder)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("key"))
        try? FileManager.default.removeItem(at: directory)
    }

    private func readCopy(_ name: String) -> SavedCopy? {
        guard ready(), let key = dataKey else { return nil }
        let url = fileURL(name, key: key)
        guard let bytes = try? Data(contentsOf: url), bytes.count >= 4 else { return nil }
        if readBigEndian(UInt32.self, from: bytes, at: 0) != 1 {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        guard bytes.count >= 14 else { return nil }
        let headerCount = 14 + Int(readBigEndian(UInt16.self, from: bytes, at: 12))
        guard bytes.count >= headerCount else { return nil }
        let header = bytes.subdata(in: 0..<headerCount)
        let confirmed = Int64(bitPattern: readBigEndian(UInt64.self, from: bytes, at: 4))
        do {
            let box = try AES.GCM.SealedBox(combined: bytes.subdata(in: headerCount..<bytes.count))
            let plain = try AES.GCM.open(box, using: key, authenticating: additionalData(name, header: header))
            try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
            let buildData = bytes.subdata(in: 14..<headerCount)
            return SavedCopy(data: plain, confirmedAt: Date(timeIntervalSince1970: Double(confirmed) / 1000), build: String(decoding: buildData, as: UTF8.self))
        } catch {
            deleteEverything()
            triedOpen = 0
            return nil
        }
    }

    private func fileURL(_ name: String, key: SymmetricKey) -> URL {
        let nameKey = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: Data("file names".utf8), using: key).withUnsafeBytes { Data($0) })
        let digest = HMAC<SHA256>.authenticationCode(for: Data(name.utf8), using: nameKey)
        return directory.appendingPathComponent(digest.withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() })
    }

    private func additionalData(_ name: String, header: Data) -> Data {
        return header + bigEndian(UInt32(self.folder.utf8.count)) + Data(self.folder.utf8) + bigEndian(UInt32(name.utf8.count)) + Data(name.utf8)
    }

    private func writeFile(_ data: Data, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var backupURL = directory
            try backupURL.setResourceValues(values)
        }
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).tmp")
        #if os(iOS)
        try data.write(to: temporary, options: [.completeFileProtection])
        #else
        try data.write(to: temporary)
        #endif
        // After a power failure a half written file would look like a changed one and cost all copies.
        let handle = try FileHandle(forWritingTo: temporary)
        try handle.synchronize()
        try handle.close()
        if rename(temporary.path, url.path) != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}

private func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
    return withUnsafeBytes(of: value.bigEndian) { Data($0) }
}

private func readBigEndian<T: FixedWidthInteger>(_ type: T.Type, from data: Data, at offset: Int) -> T {
    return data[offset..<(offset + MemoryLayout<T>.size)].reduce(0) { ($0 << 8) | T($1) }
}
