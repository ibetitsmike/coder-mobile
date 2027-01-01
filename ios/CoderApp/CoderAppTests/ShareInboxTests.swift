import CoderAuth
import CoderModels
import CoderNotifications
import Foundation
import Intents
import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ShareInboxTests {
    let inbox = ShareInbox(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func add(_ text: String, files: [String] = [], date: Date = .now, for target: ShareInbox.Target? = nil) throws {
        let staging = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let urls = try files.enumerated().map { index, name in
            let directory = staging.appending(path: String(index))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try inbox.add(text: text, files: urls, staging: staging, target: target, date: date)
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

    @Test func aNewShareRemovesAnOldOne() throws {
        try add("old", date: .now.addingTimeInterval(-ShareInbox.lifetime - 1))
        try add("new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.directory.path()).count == 1)
        #expect(inbox.hasShares())
    }

    @Test func aShareForAHeldDeploymentWaitsForTheUser() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        h.app.select(account)
        for _ in 1...2 {
            let guarded = StartGuard(defaults: h.defaults, isInBackground: { false })
            _ = guarded.holds(account.deployment)
            guarded.opening(account.deployment)
        }
        let app = AppModel(
            auth: h.app.auth, defaults: h.defaults, shareInbox: inbox,
            startGuard: StartGuard(defaults: h.defaults, isInBackground: { false })
        )
        let accountID = try #require(h.app.accountSession?.notificationID)
        let target = ShareInbox.Target(accountID: accountID, chatID: "same")
        try add("for the chat", for: target)
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.accountSession == nil && inbox.nextTarget() == target)
        app.select(account)
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.sharedChat == target)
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
        // The page can lie under a sheet, which the shell still has to close.
        #expect(app.opensShare)
        model.text = ""

        try add("closed")
        app.receiveShares()
        app.discardShares()
        #expect(!app.hasShares && !app.opensShare && !inbox.hasShares())
    }

    @Test func aShareForAChatIsNotForANewOne() throws {
        let target = ShareInbox.Target(accountID: "account", chatID: "chat")
        #expect(ShareInbox.Target(conversationID: target.conversationID) == target)
        #expect(ShareInbox.Target(conversationID: "chat") == nil)
        try add("for the chat", for: target)
        #expect(!inbox.hasShares() && inbox.nextTarget() == target)
        inbox.take { _ in Issue.record("a new chat took it") }
        var texts: [String] = []
        inbox.take(for: target) { texts.append($0.text) }
        #expect(texts == ["for the chat"])
        #expect(inbox.nextTarget() == nil)
    }

    private func signedIn() async throws -> (RefreshHarness, AppModel, String) {
        let h = try await RefreshHarness()
        let app = AppModel(auth: h.app.auth, defaults: h.defaults, shareInbox: inbox)
        app.select(try h.add("one.test", .init()))
        return (h, app, try #require(app.accountSession).notificationID)
    }

    @Test func aShareForAChatOpensItAndJoinsItsDraft() async throws {
        let (_, app, accountID) = try await signedIn()
        app.isLocked = true
        try add("look at this", for: .init(accountID: accountID, chatID: "same"))
        app.receiveShares()
        #expect(app.sharedChatTask == nil)
        app.isLocked = false
        await app.sharedChatTask?.value
        let session = try #require(app.accountSession)
        #expect(session.externalRoute == .chat(id: "same", voiceMode: false))
        #expect(app.hasShare(forChat: "same") && !app.hasShare(forChat: "other"))
        #expect(!app.opensShare)

        let composer = ChatScreenModels(session: session, chatID: "same").composer
        composer.text = "First"
        app.takeShares(into: composer)
        #expect(composer.text == "First\nlook at this")
        #expect(!app.hasShare(forChat: "same") && inbox.nextTarget() == nil)
        composer.text = ""
    }

    @Test(arguments: ["archived", "missing"])
    func aNewChatTakesAShareItsChatCannot(reason: String) async throws {
        let (h, app, accountID) = try await signedIn()
        if reason == "archived" { await h.server.archive() }
        try add("kept", for: .init(accountID: accountID, chatID: reason == "missing" ? "gone" : "same"))
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.sharedChat == nil && app.hasShares && app.opensShare)
        #expect(app.accountSession?.externalRoute == nil)
        var texts: [String] = []
        inbox.take { texts.append($0.text) }
        #expect(texts == ["kept"])
    }

    @Test(arguments: [false, true])
    func aShareForAnEndedSignInAsks(newChat: Bool) async throws {
        let (h, app, accountID) = try await signedIn()
        let target = ShareInbox.Target(accountID: accountID, chatID: "same")
        try add("private", files: ["plan.pdf"], for: target)
        let account = try #require(app.accountSession?.account)
        _ = try? await #require(app.notificationCredentials(account)).refresh()
        // The refused session is still on the screen.
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.endedShare == nil && !app.hasShares && inbox.nextTarget() == target)

        app.select(try h.add("two.test", .init()))
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.endedShare == target && !app.hasShares && !app.opensShare && inbox.nextTarget() == target)
        app.isLocked = true
        #expect(app.endedShare == nil)
        app.isLocked = false
        await app.sharedChatTask?.value
        #expect(app.endedShare == target)

        let model = try #require(app.accountSession).makeNewChat()
        app.takeShares(into: model)
        #expect(model.text.isEmpty && model.attachments.isEmpty && inbox.nextTarget() == target)

        if newChat { app.startNewChatWithEndedShare() } else { app.discardEndedShare() }
        #expect(app.endedShare == nil && inbox.nextTarget() == nil)
        #expect(app.hasShares == newChat && app.opensShare == newChat && inbox.hasShares() == newChat)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.directory.path).isEmpty == !newChat)
    }

    @Test func theQuestionShowsAboveASheetInEveryWindowUntilAnAnswer() async throws {
        let (h, app, accountID) = try await signedIn()
        let account = try #require(app.accountSession?.account)
        _ = try? await #require(app.notificationCredentials(account)).refresh()
        app.select(try h.add("two.test", .init()))
        try add("private", for: .init(accountID: accountID, chatID: "same"))

        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let roots = (0..<2).map { _ in UIHostingController(rootView: Color.clear.modifier(ShareQuestion(model: app))) }
        let windows = roots.map { root in
            let window = UIWindow(windowScene: scene)
            window.rootViewController = root
            window.makeKeyAndVisible()
            return window
        }
        defer { windows.forEach { $0.isHidden = true } }
        func wait(_ done: () -> Bool) async throws {
            for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(20)) }
            #expect(done())
        }
        func sheet() -> UIViewController {
            let sheet = UIViewController()
            roots[0].present(sheet, animated: false)
            return sheet
        }
        let first = sheet()
        app.receiveShares()
        try await wait { first.presentedViewController is UIAlertController && roots[1].presentedViewController is UIAlertController }

        // The sheet closes with the question on it.
        roots[0].dismiss(animated: false)
        try await wait { roots[0].presentedViewController is UIAlertController }

        app.discardEndedShare()
        try await wait { roots.allSatisfy { $0.presentedViewController == nil } }
    }

    @Test(arguments: [false, true])
    func aShareGoesToItsAccount(archived: Bool) async throws {
        let (h, app, accountID) = try await signedIn()
        app.select(try h.add("two.test", .init()))
        #expect(app.accountSession?.notificationID != accountID)
        if archived { await h.server.archive() }
        try add("hers", for: .init(accountID: accountID, chatID: "same"))
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.accountSession?.notificationID == accountID)
        #expect(app.hasShare(forChat: "same") == !archived && app.opensShare == archived)
    }

    @Test func sharesForSeveralChatsOpenInTurn() async throws {
        let (h, app, accountID) = try await signedIn()
        app.select(try h.add("two.test", .init()))
        let other = try #require(app.accountSession).notificationID
        try add("newer", for: .init(accountID: other, chatID: "same"))
        try add("older", date: .now.addingTimeInterval(-60), for: .init(accountID: accountID, chatID: "same"))
        app.receiveShares()
        for (id, text) in [(accountID, "older"), (other, "newer")] {
            await app.sharedChatTask?.value
            let session = try #require(app.accountSession)
            #expect(session.notificationID == id && app.hasShare(forChat: "same"))
            let composer = ChatScreenModels(session: session, chatID: "same").composer
            composer.text = ""
            app.takeShares(into: composer)
            #expect(composer.text == text)
            composer.text = ""
        }
        #expect(inbox.nextTarget() == nil)
    }

    @Test func theNextChatWaitsForUnsentFiles() async throws {
        let (h, app, accountID) = try await signedIn()
        app.select(try h.add("two.test", .init()))
        let other = try #require(app.accountSession).notificationID
        try add("", files: ["notes.txt"], date: .now.addingTimeInterval(-60), for: .init(accountID: accountID, chatID: "same"))
        try add("newer", for: .init(accountID: other, chatID: "same"))
        app.receiveShares()
        await app.sharedChatTask?.value
        let session = try #require(app.accountSession)
        let composer = ChatScreenModels(session: session, chatID: "same").composer
        app.takeShares(into: composer)
        #expect(composer.attachments.map(\.name) == ["notes.txt"])
        app.receiveShares()
        await app.sharedChatTask?.value
        #expect(app.accountSession === session && inbox.nextTarget()?.accountID == other)

        app.open(URL(string: "\(try #require(Bundle.main.bundleIdentifier))://share")!)
        await app.sharedChatTask?.value
        #expect(app.accountSession?.notificationID == other && app.hasShare(forChat: "same"))
    }

    @Test func aNewChatWithFilesStaysOpenAfterTheLookup() async throws {
        let (_, app, accountID) = try await signedIn()
        let session = try #require(app.accountSession)
        try add("", files: ["data.zip"])
        let target = ShareInbox.Target(accountID: accountID, chatID: "same")
        try add("for the chat", for: target)
        let model = session.makeNewChat()
        app.receiveShares()
        // The lookup has started and cannot end before this test waits.
        app.takeShares(into: model)
        #expect(!model.attachments.isEmpty)
        await app.sharedChatTask?.value
        #expect(session.externalRoute == nil && app.sharedChat == nil && inbox.nextTarget() == target)
        withExtendedLifetime(model) {}
    }

    @Test func theActionListsOwnRecentChats() async throws {
        let base = try await RefreshServer().chat
        func chat(_ id: String, _ seconds: TimeInterval, _ change: (inout Chat) -> Void = { _ in }) -> Chat {
            var chat = base
            chat.id = id
            chat.title = id
            chat.updatedAt = Timestamp(date: Date(timeIntervalSince1970: seconds))
            change(&chat)
            return chat
        }
        let entries = ShareSuggestions.entries([
            chat("old", 1), chat("new", 2), chat("archived", 3) { $0.archived = true }, chat("other", 3) { $0.ownerID = "x" },
            chat("child", 3) { $0.parentChatID = "old" }, chat("untitled", 3) { $0.title = "" },
        ], userID: base.ownerID, accountID: "a")
        #expect(entries.map(\.title) == ["new", "old"])
        #expect(entries.first?.target == .init(accountID: "a", chatID: "new"))

        let recent = RecentChats(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        recent.save(entries)
        #expect(recent.load() == entries)
        recent.remove(.init(accountID: "a", chatID: "new"))
        #expect(recent.load().map(\.title) == ["old"])
        recent.clear()
        #expect(recent.load().isEmpty)
    }

    @Test func aSuggestionNamesItsChat() throws {
        let interaction = ShareSuggestions.interaction(for: .init(accountID: "a", chatID: "c"), title: "Fix the race")
        let intent = try #require(interaction.intent as? INSendMessageIntent)
        #expect(intent.conversationIdentifier == "a/c")
        #expect(intent.speakableGroupName?.spokenPhrase == "Fix the race")
        #expect(interaction.identifier == "a/c" && interaction.groupIdentifier == "a")
        #expect(intent.image(forParameterNamed: \.speakableGroupName) != nil)
    }

    @Test func aFileKeepsItsName() {
        let file = URL(filePath: "/tmp/IMG_1.HEIC")
        #expect(ShareInbox.fileName(suggested: nil, file: file) == "IMG_1.HEIC")
        #expect(ShareInbox.fileName(suggested: "Beach", file: file) == "Beach.HEIC")
        #expect(ShareInbox.fileName(suggested: "Beach.png", file: file) == "Beach.png")
        #expect(ShareInbox.fileName(suggested: "1/2", file: file) == "1_2.HEIC")
    }
}
