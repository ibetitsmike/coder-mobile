import Foundation
import Observation
import SwiftUI

/// The movement of the start page's figure. Every pose follows from the time, so a page
/// that is made again by a rotation or a fold goes on where it was.
@MainActor
@Observable
public final class StartAnimation {
    struct Pose: Equatable {
        var pull = 1.0
        var swing = 0.0
        var open = 1.0
        var opacity = 1.0
    }

    /// Whether the headline and the buttons are at their place.
    private(set) var showsContent: Bool
    /// Whether the figure only blinks and swings.
    public private(set) var isResting: Bool
    private(set) var isBlinking = false
    private(set) var isRunning = false

    /// The time since the start, without the time in which the page was covered.
    @ObservationIgnored private var elapsed: TimeInterval = 0
    @ObservationIgnored private var runningSince: Date?
    @ObservationIgnored private var restStart: TimeInterval
    @ObservationIgnored private var fadesIn: Bool
    @ObservationIgnored private var blinkStart = Timing.firstBlink
    @ObservationIgnored private var pages: Set<UUID> = []
    @ObservationIgnored private var steps: Task<Void, Never>?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @MainActor (TimeInterval) async throws -> Void
    @ObservationIgnored private let blinkGap: () -> TimeInterval

    enum Timing {
        static let pull = 5.6
        static let fade = 0.9
        static let contentAtPull = 0.96
        static let firstBlink = 1.5
        static let blink = 0.24
        static let firstSwing = 5.0
        static let swing = 10.0

        static let pullCurve = UnitCurve.bezier(startControlPoint: .init(x: 0.45, y: 0), endControlPoint: .init(x: 0.25, y: 1))
        static let easeOut = UnitCurve.bezier(startControlPoint: .init(x: 0, y: 0), endControlPoint: .init(x: 0.58, y: 1))
        static let easeInOut = UnitCurve.bezier(startControlPoint: .init(x: 0.42, y: 0), endControlPoint: .init(x: 0.58, y: 1))

        /// When `pull` passes `contentAtPull`.
        static let content: TimeInterval = {
            var low = 0.0, high = 1.0
            for _ in 0..<30 {
                let middle = (low + high) / 2
                if pullCurve.value(at: middle) < contentAtPull { low = middle } else { high = middle }
            }
            return high * pull
        }()
    }

    /// - Parameter plays: false shows the final picture at once.
    public convenience init(plays: Bool) {
        self.init(plays: plays, now: Date.init, sleep: { try await Task.sleep(for: .seconds($0)) }, blinkGap: { .random(in: 3.5...6.5) })
    }

    init(
        plays: Bool, now: @escaping () -> Date,
        sleep: @escaping @MainActor (TimeInterval) async throws -> Void, blinkGap: @escaping () -> TimeInterval
    ) {
        showsContent = !plays
        isResting = !plays
        restStart = plays ? Timing.pull : 0
        fadesIn = plays
        self.now = now
        self.sleep = sleep
        self.blinkGap = blinkGap
    }

    /// Time passes only while a page shows it. A fold makes the new page before the old one goes.
    func setRunning(_ runs: Bool, for page: UUID) {
        if runs { pages.insert(page) } else { pages.remove(page) }
        let runs = !pages.isEmpty
        guard runs != isRunning else { return }
        if runs {
            runningSince = now()
        } else {
            elapsed = time(at: now())
            runningSince = nil
        }
        isRunning = runs
        scheduleSteps()
    }

    /// Goes to the end at once.
    public func finish() {
        guard !isResting else { return }
        let time = time(at: now())
        restStart = time
        if time == 0 { fadesIn = false }
        showsContent = true
        isResting = true
        scheduleSteps()
    }

    /// The content is there before the figure is at its end, so it does not tell which one.
    func skipOrReplay() {
        if isResting { replay() } else { finish() }
    }

    func replay() {
        elapsed = 0
        runningSince = isRunning ? now() : nil
        restStart = Timing.pull
        fadesIn = true
        blinkStart = Timing.firstBlink
        showsContent = false
        isResting = false
        isBlinking = false
        scheduleSteps()
    }

    func pose(at date: Date) -> Pose {
        let time = time(at: date)
        let opacity = fadesIn ? Timing.easeOut.value(at: min(1, time / Timing.fade)) : 1
        guard time >= restStart else {
            return Pose(pull: Timing.pullCurve.value(at: time / Timing.pull), opacity: opacity)
        }
        let rest = time - restStart
        return Pose(swing: Self.swing(rest), open: open(rest), opacity: opacity)
    }

    private func time(at date: Date) -> TimeInterval {
        elapsed + max(0, runningSince.map { date.timeIntervalSince($0) } ?? 0)
    }

    static func swing(_ rest: TimeInterval) -> Double {
        guard rest > Timing.firstSwing else { return Timing.easeInOut.value(at: rest / Timing.firstSwing) }
        let turns = (rest - Timing.firstSwing) / Timing.swing
        let progress = Timing.easeInOut.value(at: turns.truncatingRemainder(dividingBy: 1))
        return Int(turns).isMultiple(of: 2) ? 1 - 2 * progress : 2 * progress - 1
    }

    private func open(_ rest: TimeInterval) -> Double {
        guard rest > blinkStart, rest < blinkStart + Timing.blink else { return 1 }
        let half = (rest - blinkStart) / (Timing.blink / 2)
        let closed = half < 1 ? Timing.easeInOut.value(at: half) : 1 - Timing.easeInOut.value(at: half - 1)
        return 1 - 0.94 * closed
    }

    private func scheduleSteps() {
        steps?.cancel()
        guard isRunning else { return }
        steps = Task { [weak self, sleep] in
            while let next = self?.nextStep {
                do {
                    if let wait = self?.wait(until: next) { try await sleep(wait) }
                    try Task.checkCancellation()
                } catch { return }
                self?.step()
            }
        }
    }

    private var nextStep: TimeInterval {
        if !showsContent { return Timing.content }
        if !isResting { return Timing.pull }
        return restStart + blinkStart + (isBlinking ? Timing.blink : 0)
    }

    private func step() {
        if !showsContent {
            showsContent = true
        } else if !isResting {
            isResting = true
        } else {
            if isBlinking { blinkStart += blinkGap() }
            isBlinking.toggle()
        }
    }

    private func wait(until step: TimeInterval) -> TimeInterval { max(0, step - time(at: now())) }
}
