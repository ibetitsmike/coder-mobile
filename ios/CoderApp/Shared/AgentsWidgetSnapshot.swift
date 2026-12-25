import Foundation

/// What the Home Screen widget shows. The widget cannot sign in, so the app
/// writes this to the app group as it leaves the screen and after a
/// background check.
struct AgentsWidgetSnapshot: Codable, Equatable {
    static let kind = "com.coder.ios.widget.agents"
    /// The most chats the largest widget has room for.
    static let maxChats = 7
    /// iOS suspends the app soon after it leaves the screen, so a chat can
    /// finish without the widget knowing.
    static let freshness: TimeInterval = 10 * 60

    enum Phase: String, Codable {
        case needsYou, failed, working
    }

    struct Chat: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var phase: Phase

        var link: URL? { URL(string: "coder-ios://chat/\(id)") }
    }

    static let newChatLink = URL(string: "coder-ios://new-chat")

    /// For the widget gallery and the screen harness.
    static let sample = AgentsWidgetSnapshot(
        accountID: "sample", host: "coder.example.com",
        chats: [
            Chat(id: "sample-1", title: "Migrate auth callbacks to OIDC", phase: .needsYou),
            Chat(id: "sample-2", title: "Fix flaky provisioner test", phase: .failed),
            Chat(id: "sample-3", title: "Paginate audit log queries", phase: .working),
        ],
        checkedAt: .now
    )

    /// `SignedInSession.notificationID`.
    var accountID: String
    /// Nil with the app lock on, which also hides the chats.
    var host: String?
    var chats: [Chat]
    var checkedAt: Date
}

struct AgentsWidgetStore {
    let file: URL

    init(file: URL) {
        self.file = file
    }

    /// Nil when the build is signed without the app group.
    init?(appID: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(appID)") else { return nil }
        self.init(file: container.appending(path: "AgentsWidget.json"))
    }

    func load() -> AgentsWidgetSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(AgentsWidgetSnapshot.self, from: data)
    }

    /// iOS can redraw the widget while the device is locked, so the file
    /// stays readable after the first unlock.
    func save(_ snapshot: AgentsWidgetSnapshot) {
        try? JSONEncoder().encode(snapshot).write(to: file, options: [.completeFileProtectionUntilFirstUserAuthentication, .atomic])
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}
