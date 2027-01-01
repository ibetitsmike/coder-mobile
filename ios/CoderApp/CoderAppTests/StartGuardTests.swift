import CoderAuth
import Foundation
import Testing
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct StartGuardTests {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let one = DeploymentID(baseURL: URL(string: "https://one.test")!)!
    let two = DeploymentID(baseURL: URL(string: "https://two.test")!)!

    /// A start of the app that ends without leaving the screen.
    private func crash(_ deployment: DeploymentID) -> Bool {
        let guarded = StartGuard(defaults: defaults, isInBackground: { false })
        let held = guarded.holds(deployment)
        if !held { guarded.opening(deployment) }
        return held
    }

    private func start(at now: @escaping () -> Date = { .now }, inBackground: Bool = false) -> StartGuard {
        StartGuard(defaults: defaults, now: now, isInBackground: { inBackground })
    }

    @Test func twoCrashesInARowHoldTheDeploymentUntilTheUserChooses() {
        #expect(!crash(one))
        #expect(!crash(one))
        #expect(crash(one))
        #expect(crash(one))
        start().release()
        #expect(!crash(one))
        #expect(!crash(one))
        #expect(crash(one))
    }

    @Test func leavingTheAppDoesNotCount() {
        #expect(!crash(one))
        let guarded = start()
        #expect(!guarded.holds(one))
        guarded.opening(one)
        guarded.resignedActive()
        #expect(!crash(one))
        #expect(!crash(one))
        #expect(crash(one))
    }

    @Test func returningInTheFirstSecondsCountsAgain() {
        #expect(!crash(one))
        let guarded = start()
        #expect(!guarded.holds(one))
        guarded.opening(one)
        guarded.resignedActive()
        guarded.becameActive()
        #expect(crash(one))
    }

    @Test func aRunOfThirtySecondsClearsTheCount() {
        #expect(!crash(one))
        var now = Date()
        let guarded = start(at: { now })
        #expect(!guarded.holds(one))
        guarded.opening(one)
        now += StartGuard.trial
        guarded.becameActive()
        #expect(!crash(one))
        #expect(!crash(one))
    }

    @Test func aStartInTheBackgroundDoesNotCountUntilTheAppShows() {
        #expect(!crash(one))
        let guarded = start(inBackground: true)
        #expect(!guarded.holds(one))
        guarded.opening(one)
        #expect(!crash(one))
        #expect(crash(one))
    }

    @Test func aStartInTheBackgroundThatTheUserOpensCounts() {
        #expect(!crash(one))
        var background = true
        let guarded = StartGuard(defaults: defaults, isInBackground: { background })
        #expect(!guarded.holds(one))
        guarded.opening(one)
        guarded.resignedActive()
        background = false
        guarded.becameActive()
        #expect(crash(one))
    }

    @Test func anotherDeploymentHasItsOwnCount() {
        #expect(!crash(one))
        #expect(!crash(one))
        #expect(!crash(two))
        #expect(!crash(two))
        #expect(crash(two))
        #expect(!crash(one))
    }

    @Test func aHeldDeploymentStaysClosedAndOthersOpen() async throws {
        let h = try await RefreshHarness()
        let held = try h.add("one.test", .init())
        let other = try h.add("two.test", .init())
        h.app.select(held)
        for _ in 1...2 {
            let guarded = StartGuard(defaults: h.defaults, isInBackground: { false })
            #expect(!guarded.holds(held.deployment))
            guarded.opening(held.deployment)
        }
        func launch() -> AppModel {
            AppModel(auth: h.app.auth, defaults: h.defaults, startGuard: StartGuard(defaults: h.defaults, isInBackground: { false }))
        }
        let app = launch()
        guard case .held(let account) = app.phase else { Issue.record("opened"); return }
        #expect(account.deployment == held.deployment)
        #expect(app.accountSession == nil)
        // A notification is not the user's choice to try again.
        let accountID = try #require(h.app.accountSession?.notificationID)
        await app.openNotification(.agents, accountID: accountID)?.value
        #expect(app.accountSession == nil)
        app.switchDeployment()
        #expect(app.openSaved(other.deployment))
        #expect(app.accountSession?.account.deployment == other.deployment)

        h.app.auth.accounts.setCurrent(held.deployment)
        let retried = launch()
        retried.select(held)
        #expect(retried.accountSession?.account.deployment == held.deployment)
    }

    @Test func signingOutOfAHeldDeploymentLeavesTheOthers() async throws {
        let h = try await RefreshHarness()
        let held = try h.add("one.test", .init())
        try h.add("two.test", .init())
        h.app.auth.accounts.setCurrent(held.deployment)
        for _ in 1...2 {
            let guarded = StartGuard(defaults: h.defaults, isInBackground: { false })
            _ = guarded.holds(held.deployment)
            guarded.opening(held.deployment)
        }
        let app = AppModel(auth: h.app.auth, defaults: h.defaults, startGuard: StartGuard(defaults: h.defaults, isInBackground: { false }))
        await app.signOut()
        guard case .onboarding = app.phase else { Issue.record("still held"); return }
        #expect(app.accounts.first { $0.deployment == held.deployment }?.signedOut != false)
        #expect(app.accounts.contains { $0.deployment.rawValue.contains("two.test") && !$0.signedOut })
    }
}
