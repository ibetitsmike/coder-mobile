import Foundation

/// What the share extension leaves for the app, in the app group both can
/// reach. Each share is a directory that appears whole.
struct ShareInbox {
    /// The chat a share is for, as its suggestion in the share sheet is
    /// named.
    struct Target: Codable, Hashable {
        var accountID: String
        var chatID: String

        init(accountID: String, chatID: String) {
            self.accountID = accountID
            self.chatID = chatID
        }

        init?(conversationID: String) {
            let parts = conversationID.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            self.init(accountID: parts[0], chatID: parts[1])
        }

        var conversationID: String { "\(accountID)/\(chatID)" }
    }

    struct Share: Equatable {
        var text: String
        var files: [URL]
    }

    private struct Manifest: Codable {
        var text: String
        /// Paths inside the share's directory, in the order shared.
        var files: [String]
        var date: Date
        /// Nil for a new chat.
        var target: Target?
    }

    /// A share nobody opened the app for does not turn up days later.
    static let lifetime: TimeInterval = 24 * 60 * 60
    /// Shares are written and read only while the phone is unlocked.
    static var protection: [FileAttributeKey: Any] { [.protectionKey: FileProtectionType.complete] }
    private static let manifestName = "share.json"

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// Nil when the build is signed without the app group.
    init?(appID: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(appID)") else { return nil }
        self.init(directory: container.appending(path: "Shares", directoryHint: .isDirectory))
    }

    /// Moves `files`, which are in `staging`, along with it. Removes the shares that are too old,
    /// because the app may not be opened for a long time.
    func add(text: String, files: [URL], staging: URL, target: Target? = nil, date: Date = .now) throws {
        _ = current(now: .now)
        let prefix = staging.standardizedFileURL.path(percentEncoded: false)
        let paths = files.map { String($0.standardizedFileURL.path(percentEncoded: false).dropFirst(prefix.count)) }
        try JSONEncoder().encode(Manifest(text: text, files: paths, date: date, target: target))
            .write(to: staging.appending(path: Self.manifestName), options: .completeFileProtection)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: Self.protection)
        try FileManager.default.moveItem(at: staging, to: directory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    /// Removes the shares that are too old and says whether any is left for a
    /// new chat.
    func hasShares(now: Date = .now) -> Bool {
        current(now: now).contains { $0.1.target == nil }
    }

    /// The chat of the oldest share that is for one.
    func nextTarget(now: Date = .now) -> Target? {
        current(now: now).lazy.compactMap(\.1.target).first
    }

    /// The chat is gone, so a new one takes its shares.
    func dropTarget(_ target: Target) {
        for (url, manifest) in current(now: .now) where manifest.target == target {
            var manifest = manifest
            manifest.target = nil
            try? JSONEncoder().encode(manifest).write(to: url.appending(path: Self.manifestName), options: [.completeFileProtection, .atomic])
        }
    }

    /// Hands over every share for `target`, or for a new chat, oldest first.
    /// The files are gone once `body` returns.
    func take(for target: Target? = nil, now: Date = .now, _ body: (Share) -> Void) {
        for (url, manifest) in current(now: now) where manifest.target == target {
            body(Share(text: manifest.text, files: manifest.files.map { url.appending(path: $0) }))
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The name the other app gives, with the extension of the file it made.
    static func fileName(suggested: String?, file: URL) -> String {
        guard let suggested, !suggested.isEmpty else { return file.lastPathComponent }
        let name = suggested.replacingOccurrences(of: "/", with: "_")
        guard (name as NSString).pathExtension.isEmpty, !file.pathExtension.isEmpty else { return name }
        return name + "." + file.pathExtension
    }

    private func current(now: Date) -> [(URL, Manifest)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url in
            guard let data = try? Data(contentsOf: url.appending(path: Self.manifestName)) else { return nil }
            guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
                  now.timeIntervalSince(manifest.date) < Self.lifetime else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return (url, manifest)
        }
        .sorted { $0.1.date < $1.1.date }
    }
}
