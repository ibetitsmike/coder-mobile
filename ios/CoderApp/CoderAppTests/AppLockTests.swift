import AgentsFeature
import CoderAuth
import CoderModels
import CoderNotifications
import Foundation
import OnboardingFeature
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AppLockTests {
    @Test func leavingOnOnboardingLocksTheOtherAccounts() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        let b = try h.add("two.test", .init())
        h.app.select(a)
        h.app.requireBiometry = true
        await h.app.signOut()
        #expect(!h.app.isLocked)
        h.app.lockInBackground()
        #expect(h.app.isLocked)
        h.app.select(b)
        #expect(h.app.isLocked)
    }

    @Test func theDemoDoesNotOpenALockedApp() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        let b = try h.add("two.test", .init())
        h.app.select(a)
        h.app.requireBiometry = true
        await h.app.signOut()
        #expect(!h.app.isLocked)
        h.app.lockInBackground()
        #expect(h.app.isLocked)
        h.app.enterDemo()
        #expect(h.app.isLocked)
        h.app.select(b)
        #expect(h.app.isLocked)
        await h.app.signOut()
    }

    @Test func withoutTheLockOrAnAccountNothingLocks() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        h.app.select(a)
        h.app.requireBiometry = false
        h.app.lockInBackground()
        #expect(!h.app.isLocked)

        let empty = try await RefreshHarness()
        empty.app.requireBiometry = true
        empty.app.lockInBackground()
        #expect(!empty.app.isLocked)
    }

    @Test func aMissingPasscodeTurnsTheLockOffAndSaysSo() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        h.app.select(a)
        h.app.requireBiometry = true
        h.app.isLocked = true
        h.app.turnOffLockWithoutPasscode()
        #expect(!h.app.isLocked)
        #expect(!h.app.requireBiometry)
        #expect(h.app.lockTurnedOff)
        #expect(!AppModel(auth: h.app.auth, defaults: h.defaults).requireBiometry)
    }

    @Test func signingInNeverTurnsTheLockOff() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        let session = try #require(h.app.auth.restore(a.deployment))
        let result = OnboardingResult(
            account: a, session: session, client: h.app.auth.apiClient(for: session), user: h.server.user
        )
        h.app.requireBiometry = true
        h.app.isLocked = false
        h.app.finishOnboarding(result, requireBiometry: false)
        #expect(h.app.requireBiometry)
        h.app.requireBiometry = false
        h.app.finishOnboarding(result, requireBiometry: true)
        #expect(h.app.requireBiometry)
    }

    @Test func intentsWaitForTheLock() async throws {
        let h = try await RefreshHarness()
        let a = try h.add("one.test", .init())
        h.app.select(a)
        let session = try #require(h.app.accountSession)
        #expect(try h.app.intentSession() === session)

        h.app.requireBiometry = true
        do {
            _ = try h.app.intentSession()
            Issue.record("Expected the app lock error")
        } catch {
            guard case .locked = error else {
                Issue.record("Expected the app lock error, got \(error)")
                return
            }
        }
        #expect(try h.app.intentSession(behindLock: true) === session)
    }

    @Test func lockedChatHasNoTitle() {
        let chat = ChatEntity(lockedID: "x")
        #expect(chat.id == "x")
        #expect(chat.title == "Chat")
    }
}
