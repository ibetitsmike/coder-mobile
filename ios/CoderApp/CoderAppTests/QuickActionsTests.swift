import AgentsFeature
import CoderAuth
import CoderModels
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
        let h = try await RefreshHarness(quickActions: .shared)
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

    @Test func anotherAppModelLeavesTheActionsAlone() async throws {
        let h = try await RefreshHarness(quickActions: .shared)
        await h.server.finish(at: .now)
        h.app.select(try h.add("one.test", .init()))
        let other = try await RefreshHarness()
        other.app.select(try other.add("two.test", .init()))
        await QuickActions.shared.refreshInBackground(h.app)
        #expect(UIApplication.shared.shortcutItems?.count == 3)
        await other.app.signOut()
        #expect(UIApplication.shared.shortcutItems?.count == 3)
        await h.app.signOut()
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

    @Test func theWidgetShowsWhatNeedsTheUserFirst() async throws {
        let chat = try await RefreshServer().chat
        func row(_ id: String, _ status: ChatStatus) -> Chat {
            var row = chat
            row.id = id
            row.status = status
            return row
        }
        let ask = UUID().uuidString
        let digest = AgentsDigest(
            needsYou: [row(ask, .waiting)], failed: [row("error", .error)], working: 2,
            workingChats: [row("run", .running), row("tool", .requiresAction)]
        )
        let snapshot = AgentsWidgetSnapshot(accountID: "a", host: "one.test", digest: digest, checkedAt: .now)
        #expect(snapshot.chats.map(\.id) == [ask, "tool", "error", "run"])
        #expect(snapshot.chats.map(\.phase) == [.needsYou, .needsYou, .failed, .working])
        #expect(snapshot.chats[0].link.flatMap(ExternalRoute.init(url:)) == .chat(id: ask, voiceMode: false))
        #expect(AgentsWidgetSnapshot.newChatLink.flatMap(ExternalRoute.init(url:)) == .newChat(voiceMode: false))
    }

    @Test func leavingTheAppUpdatesTheWidget() async throws {
        let store = try #require(Bundle.main.bundleIdentifier.flatMap(AgentsWidgetStore.init(appID:)))
        store.save(.sample)
        let h = try await RefreshHarness(quickActions: .shared)
        h.app.select(try h.add("one.test", .init()))
        let accountID = try #require(h.app.accountSession?.notificationID)
        await h.server.disconnect("one.test")
        await QuickActions.shared.refreshInBackground(h.app)
        // Another account's chats do not stay when this one's cannot load.
        #expect(store.load() == nil)

        await h.server.disconnect("")
        await QuickActions.shared.refreshInBackground(h.app)
        #expect(store.load()?.accountID == accountID)
        #expect(store.load()?.chats.map(\.phase) == [.needsYou])

        h.app.requireBiometry = true
        QuickActions.shared.refresh(h.app)
        #expect(store.load()?.host == nil)
        #expect(store.load()?.chats == [])

        await h.app.signOut()
        #expect(store.load() == nil)
    }

    @Test func switchingAccountsReplacesTheWidget() async throws {
        let store = try #require(Bundle.main.bundleIdentifier.flatMap(AgentsWidgetStore.init(appID:)))
        let h = try await RefreshHarness(quickActions: .shared)
        let a = try h.add("one.test", .init())
        let b = try h.add("two.test", .init())
        h.app.select(a)
        await QuickActions.shared.refreshInBackground(h.app)
        let first = try #require(store.load()?.accountID)

        h.app.select(b)
        #expect(store.load() == nil)
        while store.load() == nil { try Task.checkCancellation(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.load()?.accountID == h.app.accountSession?.notificationID)
        #expect(store.load()?.accountID != first)
        await h.app.signOut()
    }

    @Test func aRefusedSessionShowsNoChatsOutsideTheApp() async throws {
        let store = try #require(Bundle.main.bundleIdentifier.flatMap(AgentsWidgetStore.init(appID:)))
        let recent = try #require(ShareSuggestions.recentChats)
        defer { recent.clear() }
        let h = try await RefreshHarness(quickActions: .shared)
        let account = try h.add("one.test", .init())
        h.app.select(account)
        await QuickActions.shared.refreshInBackground(h.app)
        let accountID = try #require(h.app.accountSession?.notificationID)
        #expect(store.load()?.accountID == accountID)
        let entry = RecentChats.Entry(target: .init(accountID: accountID, chatID: "a"), title: "A")
        recent.save([entry])

        _ = try? await #require(h.app.notificationCredentials(account)).refresh()
        #expect(h.app.expiredAccount?.deployment == account.deployment)
        #expect(store.load() == nil)
        #expect(UIApplication.shared.shortcutItems == [])
        #expect(recent.load() == [])

        // The user closes the question and leaves the app. An earlier version has left a list.
        h.app.expiredAccount = nil
        recent.save([entry])
        await QuickActions.shared.refreshInBackground(h.app)
        ShareSuggestions.publish(h.app)
        #expect(store.load() == nil)
        #expect(UIApplication.shared.shortcutItems == [])
        #expect(recent.load() == [])

        h.app.switchDeployment()
        recent.save([entry])
        await h.app.remove(account)
        #expect(recent.load() == [])
    }
}
