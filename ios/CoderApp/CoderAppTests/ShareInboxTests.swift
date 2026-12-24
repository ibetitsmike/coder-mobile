import CoderAuth
import CoderNotifications
import Foundation
import Testing
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ShareInboxTests {
    let inbox = ShareInbox(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func add(_ text: String, files: [String] = [], date: Date = .now) throws {
        let staging = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let urls = try files.enumerated().map { index, name in
            let directory = staging.appending(path: String(index))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try inbox.add(text: text, files: urls, staging: staging, date: date)
    }

    @Test func handsOverEveryShareOnceOldestFirst() throws {
        #expect(!inbox.hasShares())
        try add("second")
        // Two files of one name, and a name a URL would escape.
        try add("first", files: ["a b#1.png", "a b#1.png", "c.txt"], date: .now.addingTimeInterval(-60))
        #expect(inbox.hasShares())
        var texts: [String] = []
        var contents: [String] = []
        inbox.take { share in
            texts.append(share.text)
            contents += share.files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        #expect(texts == ["first", "second"])
        #expect(contents == ["a b#1.png", "a b#1.png", "c.txt"])
        #expect(!inbox.hasShares())
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.directory.path()).isEmpty)
    }

    @Test func anOldShareIsRemoved() throws {
        try add("old", date: .now.addingTimeInterval(-ShareInbox.lifetime - 1))
        #expect(!inbox.hasShares())
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.directory.path()).isEmpty)
    }

    @Test func aShareWaitsForTheNewChatPage() async throws {
        let h = try await RefreshHarness()
        let app = AppModel(auth: h.app.auth, defaults: h.defaults, shareInbox: inbox)
        app.receiveShares()
        #expect(!app.opensShare)

        try add("https://coder.com")
        app.receiveShares()
        #expect(app.hasShares && app.opensShare)
        // Coming back to the app does not open the page a second time.
        app.opensShare = false
        app.receiveShares()
        #expect(app.hasShares && !app.opensShare)
        app.open(URL(string: "\(try #require(Bundle.main.bundleIdentifier))://share")!)
        #expect(app.opensShare)

        app.isLocked = true
        #expect(!app.canTakeShares)
        app.isLocked = false
        #expect(app.canTakeShares)

        app.select(try h.add("one.test", .init()))
        let model = try #require(app.accountSession).makeNewChat()
        model.text = ""
        app.takeShares(into: model)
        #expect(model.text == "https://coder.com")
        #expect(!app.hasShares)
        model.text = ""

        try add("closed")
        app.receiveShares()
        app.discardShares()
        #expect(!app.hasShares && !app.opensShare && !inbox.hasShares())
    }

    @Test func aFileKeepsItsName() {
        let file = URL(filePath: "/tmp/IMG_1.HEIC")
        #expect(ShareInbox.fileName(suggested: nil, file: file) == "IMG_1.HEIC")
        #expect(ShareInbox.fileName(suggested: "Beach", file: file) == "Beach.HEIC")
        #expect(ShareInbox.fileName(suggested: "Beach.png", file: file) == "Beach.png")
        #expect(ShareInbox.fileName(suggested: "1/2", file: file) == "1_2.HEIC")
    }
}
