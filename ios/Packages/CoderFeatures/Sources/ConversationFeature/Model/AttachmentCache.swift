import CryptoKit
import Foundation

/// Downloaded attachment bytes for one account, under
/// `Caches/Attachments/<account>/<key>/<file name>`. Each file keeps its
/// clean download name so Quick Look and the share sheet show it, and the
/// least recently used files go first once the cache passes its cap.
public actor AttachmentCache {
    public nonisolated let root: URL
    private let capacityBytes: Int64
    private let fileManager = FileManager.default

    public init(root: URL, capacityBytes: Int64 = 256 * 1024 * 1024) {
        self.root = root
        self.capacityBytes = capacityBytes
    }

    /// The cache of the account at `deployment` for `userID`. The folder
    /// name is a digest, so no host or user ID shows on disk.
    public static func forAccount(deployment: String, userID: String) -> AttachmentCache {
        AttachmentCache(root: accountRoot(deployment: deployment, userID: userID))
    }

    public static func accountRoot(deployment: String, userID: String) -> URL {
        let digest = SHA256.hash(data: Data("\(deployment)|\(userID)".utf8))
        let name = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return attachmentsRoot.appendingPathComponent(name, isDirectory: true)
    }

    static var attachmentsRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Attachments", isDirectory: true)
    }

    /// Deletes an account's cached files (sign out, session end, removal).
    public static func purge(deployment: String, userID: String) {
        try? FileManager.default.removeItem(at: accountRoot(deployment: deployment, userID: userID))
    }

    /// The cached file for `key`, marked as just used, or nil.
    public func file(for key: String) -> URL? {
        let folder = folder(for: key)
        guard let name = try? fileManager.contentsOfDirectory(atPath: folder.path).first else { return nil }
        let url = folder.appendingPathComponent(name)
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// Writes `data` as `fileName` for `key`, then trims the cache to its cap.
    @discardableResult
    public func store(_ data: Data, key: String, fileName: String) throws -> URL {
        let folder = folder(for: key)
        try? fileManager.removeItem(at: folder)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        excludeRootFromBackup()
        let url = folder.appendingPathComponent(sanitizeChatFileName(fileName))
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        trim(keeping: key)
        return url
    }

    // MARK: Internals

    private func folder(for key: String) -> URL {
        root.appendingPathComponent(folderName(key), isDirectory: true)
    }

    private struct Entry {
        var folder: URL
        var size: Int64
        var usedAt: Date
    }

    private func entries() -> [Entry] {
        let folders = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
            guard let file = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)))?.first,
                  let values = try? file.resourceValues(forKeys: keys)
            else { return nil }
            return Entry(folder: folder, size: Int64(values.fileSize ?? 0), usedAt: values.contentModificationDate ?? .distantPast)
        }
    }

    private func trim(keeping key: String) {
        var all = entries().sorted { $0.usedAt < $1.usedAt }
        var total = all.reduce(0) { $0 + $1.size }
        let kept = folder(for: key).standardizedFileURL
        while total > capacityBytes, let oldest = all.first {
            all.removeFirst()
            if oldest.folder.standardizedFileURL == kept { continue }
            try? fileManager.removeItem(at: oldest.folder)
            total -= oldest.size
        }
    }

    private func excludeRootFromBackup() {
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// A folder name for a cache key: file IDs are UUIDs, other keys are hashed.
func folderName(_ key: String) -> String {
    if key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), key.count <= 64 { return key }
    return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// The cache key of a file part: its file ID, or a digest of inline data.
func attachmentCacheKey(_ file: ChatFilePartKey) -> String {
    switch file {
    case .fileID(let id): id
    case .inline(let data): "inline-" + SHA256.hash(data: Data(data.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Where a file part's bytes come from (`getAttachmentHref`).
enum ChatFilePartKey: Hashable, Sendable {
    case fileID(String)
    case inline(String)
}
