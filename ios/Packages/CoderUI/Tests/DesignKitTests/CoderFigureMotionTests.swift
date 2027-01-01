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
        for _ in 0..<200 {
            if durations.count >= count { return true }
            await Task.yield()
        }
        return durations.count >= count
    }

    func releaseAll() {
        let pending = continuations
        continuations.removeAll()
        for continuation in pending { continuation.resume() }
    }

    func drain() async -> Bool {
        let initialCount = durations.count
        var active = !continuations.isEmpty
        var emptyYields = 0
        for _ in 0..<200 {
            await Task.yield()
            if durations.count > initialCount || !continuations.isEmpty { active = true }
            if continuations.isEmpty {
                emptyYields += 1
                if active && emptyYields == 4 { return true }
            } else {
                emptyYields = 0
                releaseAll()
            }
        }
        return false
    }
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
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }

    @Test func needsYouRaisesAndKeepsLooking() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.look(-1)
        #expect(await sleeps.drain())
        #expect(motion.pose.look == 0)
        motion.needsYou = true
        #expect(await sleeps.drain())
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouAgainWithTheSameValueStartsNothing() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        #expect(await sleeps.drain())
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
        motion.standUp()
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
        #expect(await sleeps.drain())
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }

    @Test func needsYouDuringTheDipStillStands() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.waitForSleeps(1))
        motion.needsYou = true
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.open == 1)
    }

    @Test func needsYouOffDuringABlinkOpensTheEyes() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        for _ in 0..<200 {
            if motion.pose.open == 0.08 { break }
            await Task.yield()
        }
        #expect(motion.pose.open == 0.08)
        motion.needsYou = false
        #expect(await sleeps.drain())
        #expect(motion.pose.open == 1)
        #expect(motion.pose.rise == 0)
        #expect(motion.pose.look == 0)
    }

    @Test func aLookDuringAPressEndsThePress() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.drain())
        motion.tap()
        for _ in 0..<200 {
            if motion.pose.press == 1 { break }
            await Task.yield()
        }
        #expect(motion.pose.press == 1)
        motion.look(1)
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
        #expect(motion.pose == CoderFigurePose())
        #expect(sleeps.durations.count == count)
    }

    @Test func reduceMotionDuringABlinkEndsIt() async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.needsYou = true
        for _ in 0..<200 {
            if motion.pose.open == 0.08 { break }
            await Task.yield()
        }
        #expect(motion.pose.open == 0.08)
        motion.reduceMotion = true
        #expect(motion.pose.open == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        let count = sleeps.durations.count
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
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
        #expect(await sleeps.drain())
        motion.look(1)
        for _ in 0..<200 {
            if motion.pose.look == 1 { break }
            await Task.yield()
        }
        #expect(motion.pose.look == 1)
        motion.tap()
        #expect(await sleeps.drain())
        #expect(motion.pose.look == 0)
        #expect(motion.pose.press == 0)
        #expect(motion.pose.open == 1)
    }

    @Test(arguments: [Movement.standUp, .look, .tap])
    func needsYouRightBeforeAnotherMovementStillRises(movement: Movement) async {
        let sleeps = SleepController()
        let motion = CoderFigureMotion(sleep: { try await sleeps.sleep($0) })
        motion.standUp()
        #expect(await sleeps.drain())
        motion.needsYou = true
        switch movement {
        case .standUp:
            motion.standUp()
        case .look:
            motion.look(1)
        case .tap:
            motion.tap()
        }
        #expect(await sleeps.drain())
        #expect(motion.pose.pose == 1)
        #expect(motion.pose.rise == 1)
        #expect(motion.pose.look == 0.4)
        #expect(motion.pose.open == 1)
        #expect(motion.pose.press == 0)
    }
}
