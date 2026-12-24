import Foundation

/// What the share extension leaves for the app, in the app group both can
/// reach. Each share is a directory that appears whole.
struct ShareInbox {
    struct Share: Equatable {
        var text: String
        var files: [URL]
    }

    private struct Manifest: Codable {
        var text: String
        /// Paths inside the share's directory, in the order shared.
        var files: [String]
        var date: Date
    }

    /// A share nobody opened the app for does not turn up days later.
    static let lifetime: TimeInterval = 24 * 60 * 60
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

    /// Moves `files`, which are in `staging`, along with it.
    func add(text: String, files: [URL], staging: URL, date: Date = .now) throws {
        let prefix = staging.standardizedFileURL.path(percentEncoded: false)
        let paths = files.map { String($0.standardizedFileURL.path(percentEncoded: false).dropFirst(prefix.count)) }
        try JSONEncoder().encode(Manifest(text: text, files: paths, date: date))
            .write(to: staging.appending(path: Self.manifestName), options: .completeFileProtection)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: directory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    /// Removes the shares that are too old and says whether any is left.
    func hasShares(now: Date = .now) -> Bool {
        !current(now: now).isEmpty
    }

    /// Hands over every share, oldest first. The files are gone once `body`
    /// returns.
    func take(now: Date = .now, _ body: (Share) -> Void) {
        for (url, manifest) in current(now: now) {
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
