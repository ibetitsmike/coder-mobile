import CryptoKit
import Foundation

@MainActor
public final class SavedCopiesLibrary {
    private let root: URL
    private let keyStore: any CopyKeyStore
    private let build: String
    private let isLocked: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private var stores: [String: SavedCopies] = [:]
    private var predecessors: [String: Task<Void, Never>] = [:]

    public init(root: URL, keyStore: any CopyKeyStore, build: String,
        isLocked: @escaping @Sendable () -> Bool, now: @escaping @Sendable () -> Date = { .now }) {
        self.root = root
        self.keyStore = keyStore
        self.build = build
        self.isLocked = isLocked
        self.now = now
    }

    public static nonisolated func folder(deployment: String, userID: String) -> String {
        let digest = SHA256.hash(data: Data("\(deployment)|\(userID)".utf8))
        return digest.withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() }
    }

    public func store(_ folder: String) -> SavedCopies {
        if let known = stores[folder] { return known }
        let copies = SavedCopies(directory: root.appendingPathComponent(folder), keyStore: keyStore,
            build: build, isLocked: isLocked, now: now, after: predecessors[folder])
        stores[folder] = copies
        predecessors[folder] = nil
        return copies
    }

    @discardableResult
    public func end(_ folder: String) -> Task<Void, Never> {
        let task = store(folder).deleteAll(isFinal: true)
        stores[folder] = nil
        predecessors[folder] = task
        return task
    }

    /// Returns whether it ran to its end.
    @discardableResult
    public func cleanUp(keeping folders: Set<String>) async -> Bool {
        guard !isLocked() else { return false }
        let root = self.root
        let listing = Task.detached { () -> [URL]? in
            do {
                return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                    .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            } catch {
                let error = error as NSError
                if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoSuchFileError { return [] }
                return nil
            }
        }
        let entries = await listing.value
        guard let entries else { return false }
        for entry in entries {
            let folder = entry.lastPathComponent
            if folders.contains(folder) {
                await store(folder).prune()
            } else {
                await store(folder).deleteAll(isFinal: false).value
            }
        }
        // Keychain items outlive the app, its files do not.
        guard let keyFolders = try? keyStore.folders() else { return false }
        for folder in keyFolders where stores[folder] == nil {
            let keyCheck = Task.detached { () -> Bool in
                let url = root.appendingPathComponent(folder).appendingPathComponent("key")
                return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            let hasKey = await keyCheck.value
            if !hasKey { try? keyStore.delete(folder: folder) }
        }
        return true
    }
}
