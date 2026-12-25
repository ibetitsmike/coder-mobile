import Foundation

/// The chats the "Add to a Coder chat" action lists. The app writes them to
/// the app group as it leaves the screen, since the action cannot sign in.
struct RecentChats {
    struct Entry: Codable, Equatable {
        var target: ShareInbox.Target
        var title: String
    }

    let file: URL

    init(file: URL) {
        self.file = file
    }

    /// Nil when the build is signed without the app group.
    init?(appID: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(appID)") else { return nil }
        self.init(file: container.appending(path: "RecentChats.json"))
    }

    func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    func save(_ entries: [Entry]) {
        try? JSONEncoder().encode(entries).write(to: file, options: [.completeFileProtection, .atomic])
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}
