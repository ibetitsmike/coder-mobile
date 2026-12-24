import CoderAuth
import CoderNotifications
import Foundation
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct QuickActionsTests {
    @Test func itemsFollowAccessAndWaitingChats() async throws {
        let chat = try await RefreshServer().chat
        var other = chat
        other.id = "other"
        func types(_ items: [UIApplicationShortcutItem]) -> [QuickActions.Kind?] { items.map { .init(rawValue: $0.type) } }

        #expect(types(QuickActions.items(canUseAgents: true, needsYou: [], accountID: "a")) == [.newChat, .workspaces])
        #expect(types(QuickActions.items(canUseAgents: false, needsYou: [chat], accountID: "a")) == [.workspaces])
        let items = QuickActions.items(canUseAgents: true, needsYou: [chat, other], accountID: "a")
        #expect(types(items) == [.newChat, .workspaces, .needsYou])
        #expect(items.last?.localizedSubtitle == "2 chats")
        #expect(QuickActions.items(canUseAgents: true, needsYou: [chat], accountID: "a").last?.localizedSubtitle == "1 chat")
    }

    @Test func anActionOpensItsPlace() async throws {
        let h = try await RefreshHarness()
        let account = try h.add("one.test", .init())
        h.app.select(account)
        let session = try #require(h.app.accountSession)
        let items = QuickActions.items(canUseAgents: true, needsYou: [await h.server.chat], accountID: session.notificationID)

        QuickActions.perform(items[0], in: h.app)
        #expect(session.externalRoute == .newChat(voiceMode: false))
        QuickActions.perform(items[1], in: h.app)
        #expect(session.externalRoute == .workspaces)
        QuickActions.perform(items[2], in: h.app)
        while session.externalRoute == .workspaces { try Task.checkCancellation(); await Task.yield() }
        #expect(session.externalRoute == .chat(id: "same", voiceMode: false))
    }

    @Test func leavingTheAppPublishesAndSignOutClears() async throws {
        let h = try await RefreshHarness()
        await h.server.finish(at: .now)
        h.app.select(try h.add("one.test", .init()))
        QuickActions.shared.refresh(h.app)
        #expect(UIApplication.shared.shortcutItems?.count == 2)
        while UIApplication.shared.shortcutItems?.count != 3 { try Task.checkCancellation(); try await Task.sleep(for: .milliseconds(10)) }

        h.app.requireBiometry = true
        QuickActions.shared.refresh(h.app)
        #expect(UIApplication.shared.shortcutItems?.count == 2)

        await h.app.signOut()
        #expect(UIApplication.shared.shortcutItems?.isEmpty != false)
    }

    @Test func aSavedDeploymentOpensWithoutSigningInAgain() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        let b = try h.add("two.test", .init())
        h.app.select(a)
        await h.app.signOut()
        #expect(!h.app.openSaved(a.deployment))
        #expect(h.app.openSaved(b.deployment))
        #expect(h.app.accountSession?.account.deployment == b.deployment)
        #expect(!h.app.isLocked)
    }

    @Test func signingOutOnTheLockScreenKeepsTheOthersLocked() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        let b = try h.add("two.test", .init())
        h.app.select(a)
        h.app.requireBiometry = true
        h.app.isLocked = true
        await h.app.signOut()
        #expect(h.app.accountSession == nil)
        #expect(h.app.isLocked)
        // A launch in between does not forget it.
        #expect(AppModel(auth: h.app.auth, defaults: h.defaults).isLocked)
        #expect(h.app.openSaved(b.deployment))
        #expect(h.app.isLocked)
        await h.app.signOut()
        #expect(!h.app.isLocked)
    }
}
