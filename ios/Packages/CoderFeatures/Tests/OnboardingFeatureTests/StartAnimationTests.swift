import Foundation
@testable import OnboardingFeature
import Testing

@MainActor
@Suite("Start animation")
struct StartAnimationTests {
    /// A clock that moves only when the animation waits, or by hand.
    private final class Clock {
        var now = Date(timeIntervalSinceReferenceDate: 0)
        var waits: [CheckedContinuation<Void, Error>] = []
        var lengths: [TimeInterval] = []
    }

    private let clock = Clock()
    private let page = UUID()

    private func animation(plays: Bool = true) -> StartAnimation {
        let clock = clock
        return StartAnimation(plays: plays, now: { clock.now }, sleep: { length in
            clock.lengths.append(length)
            try await withCheckedThrowingContinuation { clock.waits.append($0) }
        }, blinkGap: { 4 })
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }

    private func endWait() async {
        await until { !clock.waits.isEmpty }
        clock.now += clock.lengths.last ?? 0
        clock.waits.removeFirst().resume()
    }

    private func pose(_ animation: StartAnimation, after seconds: TimeInterval) -> StartAnimation.Pose {
        animation.pose(at: Date(timeIntervalSinceReferenceDate: seconds))
    }

    @Test func itPlaysOnceAndThenRests() async {
        let animation = animation()
        #expect(!animation.showsContent)
        animation.setRunning(true, for: page)
        #expect(pose(animation, after: 0) == .init(pull: 0, swing: 0, open: 1, opacity: 0))
        #expect(pose(animation, after: 0.9).opacity == 1)
        await endWait()
        await until { animation.showsContent }
        #expect(!animation.isResting)
        #expect(abs(animation.pose(at: clock.now).pull - 0.96) < 0.001)
        await endWait()
        await until { animation.isResting }
        #expect(abs(clock.now.timeIntervalSinceReferenceDate - 5.6) < 0.001)
        #expect(pose(animation, after: 5.6).pull == 1)
    }

    @Test func itBlinksAndSwingsAtRest() async {
        let animation = animation(plays: false)
        #expect(animation.showsContent && animation.isResting)
        animation.setRunning(true, for: page)
        #expect(pose(animation, after: 0) == .init())
        for start in [1.5, 5.5] {
            await endWait()
            await until { animation.isBlinking }
            #expect(pose(animation, after: start).open == 1)
            #expect(abs(pose(animation, after: start + 0.12).open - 0.06) < 0.001)
            await endWait()
            await until { !animation.isBlinking }
            #expect(animation.pose(at: clock.now).open == 1)
        }
        #expect(StartAnimation.swing(5) == 1)
        #expect(abs(StartAnimation.swing(10)) < 0.001)
        #expect(StartAnimation.swing(15) == -1)
        #expect(StartAnimation.swing(25) == 1)
    }

    @Test func aTapEndsItAndAnotherPlaysItAgain() {
        let animation = animation()
        animation.setRunning(true, for: page)
        clock.now += 2
        animation.skipOrReplay()
        #expect(animation.showsContent && animation.isResting)
        #expect(animation.pose(at: clock.now).pull == 1)
        clock.now += 3
        animation.skipOrReplay()
        #expect(!animation.showsContent && !animation.isResting)
        #expect(animation.pose(at: clock.now).pull == 0)
    }

    @Test func aTapBetweenTheContentAndTheEndEndsIt() async {
        let animation = animation()
        animation.setRunning(true, for: page)
        await endWait()
        await until { animation.showsContent }
        #expect(!animation.isResting)
        animation.skipOrReplay()
        #expect(animation.showsContent && animation.isResting)
        #expect(animation.pose(at: clock.now).pull == 1)
    }

    @Test func noTimePassesWhileThePageIsCovered() async {
        let animation = animation()
        animation.setRunning(true, for: page)
        await until { clock.lengths.count == 1 }
        clock.now += 1
        let before = animation.pose(at: clock.now)
        animation.setRunning(false, for: page)
        clock.now += 100
        #expect(animation.pose(at: clock.now) == before)
        #expect(!animation.showsContent)
        animation.setRunning(true, for: page)
        #expect(animation.pose(at: clock.now) == before)
        await until { clock.lengths.count == 2 }
        #expect(abs(clock.lengths[1] - (clock.lengths[0] - 1)) < 0.001)
    }

    /// A fold makes the new page before the old one goes.
    @Test func itGoesOnWhenAnotherPageTakesOver() {
        let animation = animation()
        let other = UUID()
        animation.setRunning(true, for: page)
        animation.setRunning(true, for: other)
        animation.setRunning(false, for: page)
        #expect(animation.isRunning)
        animation.setRunning(false, for: other)
        #expect(!animation.isRunning)
    }

    @Test func aPageThatNeverPlayedCanShowTheFinalPicture() {
        let animation = animation()
        animation.finish()
        animation.setRunning(true, for: page)
        #expect(animation.pose(at: clock.now) == .init())
    }
}
