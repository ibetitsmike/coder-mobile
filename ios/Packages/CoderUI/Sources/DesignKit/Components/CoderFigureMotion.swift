import Observation
import SwiftUI

@MainActor
@Observable
public final class CoderFigureMotion {
    public private(set) var pose = CoderFigurePose(pose: 0)
    /// 0 while it lies as an outline, 1 while it stands.
    public var standing: CGFloat { pose.pose }
    public var reduceMotion = false {
        didSet { if reduceMotion { stop() } }
    }
    public var needsYou = false {
        didSet {
            guard needsYou != oldValue else { return }
            if reduceMotion {
                stop()
            } else {
                start {
                    self.recover()
                    try await self.showNeedsYou()
                }
            }
        }
    }
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void
    private(set) var running: Task<Void, Never>?

    public init(sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    private var restLook: CGFloat { needsYou ? 0.4 : 0 }
    private var restRise: CGFloat { needsYou ? 1 : 0 }

    /// Lies until `delay` is over, as the rail that brings it still moves.
    public func standUp(after delay: Duration = .zero) {
        if reduceMotion { stop(); return }
        start {
            self.pose.pose = 0
            self.pose.open = 1
            self.pose.press = 0
            self.pose.look = self.restLook
            self.pose.rise = self.restRise
            if delay > .zero { try await self.pause(delay) }
            withAnimation(.easeOut(duration: 0.11)) { self.pose.pose = -0.12 }
            try await self.pause(.seconds(0.11))
            withAnimation(.spring(duration: 0.65, bounce: 0.28)) { self.pose.pose = 1 }
            try await self.pause(.seconds(0.74))
            try await self.blink()
        }
    }

    /// Goes down with the rail that closes. It stands again once the rail is gone, which can come back without a tap.
    public func lieDown() {
        if reduceMotion { return }
        start {
            withAnimation(SideColumns.animation) {
                self.pose.pose = 0
                self.pose.rise = 0
            }
            try await self.pause(.seconds(0.6))
            self.end()
        }
    }

    public func look(_ direction: CGFloat) {
        if reduceMotion { return }
        start {
            self.recover()
            withAnimation(.easeInOut(duration: 0.2)) { self.pose.rise = self.restRise }
            try await self.stand()
            withAnimation(.easeInOut(duration: 0.12)) { self.pose.look = direction }
            try await self.pause(.seconds(0.12))
            try await self.blink()
            try await self.pause(.seconds(0.5))
            withAnimation(.easeInOut(duration: 0.2)) { self.pose.look = self.restLook }
            try await self.pause(.seconds(0.2))
        }
    }

    public func tap() {
        if reduceMotion { return }
        start {
            self.recover()
            withAnimation(.easeInOut(duration: 0.2)) { self.pose.look = self.restLook; self.pose.rise = self.restRise }
            try await self.stand()
            withAnimation(.easeOut(duration: 0.09)) { self.pose.press = 1 }
            try await self.pause(.seconds(0.09))
            withAnimation(.easeInOut(duration: 0.2)) { self.pose.press = 0 }
            try await self.pause(.seconds(0.2))
            try await self.blink()
        }
    }

    public func stop() {
        running?.cancel()
        running = nil
        end()
    }

    private func start(_ movement: @escaping @MainActor () async throws -> Void) {
        running?.cancel()
        running = Task {
            guard !Task.isCancelled else { return }
            do { try await movement() } catch {}
        }
    }

    private func pause(_ duration: Duration) async throws {
        guard !Task.isCancelled else { throw CancellationError() }
        try await sleep(duration)
        guard !Task.isCancelled else { throw CancellationError() }
    }

    private func recover() {
        withAnimation(.easeOut(duration: 0.1)) {
            pose.open = 1
            pose.press = 0
        }
    }

    private func stand() async throws {
        guard pose.pose != 1 else { return }
        withAnimation(.spring(duration: 0.65, bounce: 0.28)) { pose.pose = 1 }
        try await pause(.seconds(0.65))
    }

    private func blink() async throws {
        guard !Task.isCancelled else { throw CancellationError() }
        withAnimation(.linear(duration: 0.1)) { pose.open = 0.08 }
        try await pause(.seconds(0.1))
        withAnimation(.linear(duration: 0.16)) { pose.open = 1 }
        try await pause(.seconds(0.16))
    }

    private func showNeedsYou() async throws {
        if pose.pose != 1 {
            withAnimation(.spring(duration: 0.65, bounce: 0.28)) {
                pose.pose = 1
                pose.rise = restRise
            }
        } else {
            withAnimation(needsYou ? .spring(duration: 0.65, bounce: 0.28) : .easeInOut(duration: 0.3)) {
                pose.rise = restRise
            }
        }
        withAnimation(.easeInOut(duration: needsYou ? 0.2 : 0.3)) { pose.look = restLook }
        if needsYou {
            try await blink()
            try await pause(.seconds(0.39))
        } else {
            try await pause(.seconds(0.3))
        }
    }

    private func end() {
        pose.pose = 1
        pose.rise = restRise
        pose.open = 1
        pose.press = 0
        pose.look = restLook
    }
}
