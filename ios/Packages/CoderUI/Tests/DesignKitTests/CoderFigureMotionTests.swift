@testable import DesignKit
import Testing

@MainActor
private final class SleepController: @unchecked Sendable {
    private(set) var durations: [Duration] = []
    private var continuations: [CheckedContinuation<Void, Error>] = []

    func sleep(_ duration: Duration) async throws {
        durations.append(duration)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuations.append(continuation)
        }
    }

    func waitForSleeps(_ count: Int) async -> Bool {
        await until { durations.count >= count }
    }

    func releaseAll() {
        let pending = continuations
        continuations.removeAll()
        for continuation in pending { continuation.resume() }
    }

    /// Lets every sleep end until the movement is over.
    func drain(_ motion: CoderFigureMotion) async -> Bool {
        var isOver = false
        let movement = motion.running
        Task {
            await movement?.value
            isOver = true
        }
        return await until {
            releaseAll()
            return isOver
        }
    }
}

/// A yield alone gives up too early when other suites keep the main actor busy.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<5_000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return condition()
}

@Suite
@MainActor
struct CoderFigureMotionTests {
    @Test func standUpEndsStandingWithOpenEyes() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        sleeps.releaseAll()
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.look == 0)
    }

    @Test func aNewMovementCancelsTheOneBefore() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        sleeps.releaseAll()
        #expect(await sleeps.waitForSleeps(2))
        motion.tap()
        #expect(await sleeps.waitForSleeps(3))
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }

    @Test func needsYouRaisesAndKeepsLooking() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.look(-1)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.look == 0)
        motion.needsYou = true
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouAgainWithTheSameValueStartsNothing() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        #expect(await sleeps.drain(motion))
        let count = sleeps.durations.count
        motion.needsYou = true
        await Task.yield()
        #expect(sleeps.durations.count == count)
        motion.stop()
        sleeps.releaseAll()
    }

    @Test func reduceMotionStartsNoSleep() {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.reduceMotion = true
        motion.standUp(after: .seconds(0.25))
        motion.lieDown()
        #expect(motion.pose.pose == 1)
        motion.look(-1)
        motion.tap()
        motion.needsYou = true
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        motion.needsYou = false
        motion.stop()
        #expect(sleeps.durations.isEmpty)
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.look == 0)
        #expect(motion.pose.rise == 0)
    }

    @Test func stopEndsInRest() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.stop()
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }

    @Test func itLiesUntilTheRailHasArrived() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.stop()
        motion.standUp(after: .seconds(0.25))
        #expect(await sleeps.waitForSleeps(1))
        #expect(sleeps.durations == [.seconds(0.25)])
        #expect(motion.pose.pose == 0)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
    }

    @Test(arguments: [false, true])
    func itGoesDownWithTheRailAndStandsWhenTheRailComesBack(needsYou: Bool) async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = needsYou
        #expect(await sleeps.drain(motion))
        motion.stop()
        let count = sleeps.durations.count
        motion.lieDown()
        #expect(await sleeps.waitForSleeps(count + 1))
        #expect(motion.pose.pose == 0)
        #expect(motion.pose.rise == 0)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.rise == (needsYou ? 1 : 0))
    }

    @Test func fastTapsOnTheRailEndInTheLastMovement() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp(after: .seconds(0.25))
        #expect(await sleeps.waitForSleeps(1))
        motion.lieDown()
        #expect(await sleeps.waitForSleeps(2))
        motion.standUp(after: .seconds(0.25))
        #expect(await sleeps.waitForSleeps(3))
        #expect(motion.pose.pose == 0)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouDuringTheDipStillStands() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.needsYou = true
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouRightAfterStandUpStillStands() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        motion.needsYou = true
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
    }

    @Test func aTapDuringTheDipStillStands() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.tap()
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouOffDuringABlinkOpensTheEyes() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        #expect(await until { motion.pose.open == 0.08 })
        motion.needsYou = false
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.open == 1)
        #expect(motion.pose.rise == 0)
        #expect(motion.pose.look == 0)
    }

    @Test func aLookDuringAPressEndsThePress() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.drain(motion))
        motion.tap()
        #expect(await until { motion.pose.press == 1 })
        motion.look(1)
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.press == 0)
        #expect(motion.pose.look == 0)
        #expect(motion.pose.open == 1)
    }

    @Test func reduceMotionDuringAMovementEndsIt() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.reduceMotion = true
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.look == 0)
        let count = sleeps.durations.count
        #expect(await sleeps.drain(motion))
        #expect(motion.pose == CoderFigurePose())
        #expect(sleeps.durations.count == count)
    }

    @Test func reduceMotionDuringABlinkEndsIt() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        #expect(await until { motion.pose.open == 0.08 })
        motion.reduceMotion = true
        #expect(motion.pose.open == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        let count = sleeps.durations.count
        #expect(await sleeps.drain(motion))
        #expect(motion.pose == CoderFigurePose(look: 0.4, rise: 1))
        #expect(sleeps.durations.count == count)
    }

    @Test func aStopAndAReturnStandAgain() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.stop()
        #expect(motion.pose.pose == 1)
        motion.standUp()
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }

    enum Movement: Sendable {
        case standUp
        case look
        case tap
    }

    @Test func aTapDuringALookLooksBack() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.drain(motion))
        motion.look(1)
        #expect(await until { motion.pose.look == 1 })
        motion.tap()
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.look == 0)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.open == 1)
    }

    @Test(arguments: [Movement.standUp, .look, .tap])
    func needsYouRightBeforeAnotherMovementStillRises(movement: Movement) async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.drain(motion))
        motion.needsYou = true
        switch movement {
        case .standUp:
            motion.standUp()
        case .look:
            motion.look(1)
        case .tap:
            motion.tap()
        }
        #expect(await sleeps.drain(motion))
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }
}
