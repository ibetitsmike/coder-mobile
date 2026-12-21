#if DEBUG
import Foundation
import QuartzCore
import Synchronization

/// Time spent in named spans and counts of hot paths, split by thread, for
/// the `Debug-StreamPerf` and `Debug-ListPerf` harnesses. Spans can nest, so
/// their totals can overlap.
public enum StreamPerfSpans {
    public struct Total: Sendable {
        public var mainMs = 0.0
        public var mainCount = 0
        public var mainMaxMs = 0.0
        public var otherMs = 0.0
        public var otherCount = 0
    }

    private static let state = Mutex<(active: Bool, totals: [String: Total])>((false, [:]))

    public static var isActive: Bool {
        get { state.withLock { $0.active } }
        set { state.withLock { $0.active = newValue } }
    }

    @inline(__always)
    public static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard isActive else { return try body() }
        let start = CACurrentMediaTime()
        defer { add(name, ms: (CACurrentMediaTime() - start) * 1000) }
        return try body()
    }

    /// `let span = begin(); defer { end("name", span) }` times the rest of
    /// a scope.
    public static func begin() -> Double {
        isActive ? CACurrentMediaTime() : -1
    }

    public static func end(_ name: String, _ start: Double) {
        guard start >= 0 else { return }
        add(name, ms: (CACurrentMediaTime() - start) * 1000)
    }

    public static func add(_ name: String, ms: Double) {
        let isMain = Thread.isMainThread
        state.withLock { state in
            guard state.active else { return }
            var total = state.totals[name, default: Total()]
            if isMain {
                total.mainMs += ms
                total.mainCount += 1
                total.mainMaxMs = max(total.mainMaxMs, ms)
            } else {
                total.otherMs += ms
                total.otherCount += 1
            }
            state.totals[name] = total
        }
    }

    /// Counts an event with no duration.
    public static func count(_ name: String, _ amount: Int = 1) {
        let isMain = Thread.isMainThread
        state.withLock { state in
            guard state.active else { return }
            var total = state.totals[name, default: Total()]
            if isMain { total.mainCount += amount } else { total.otherCount += amount }
            state.totals[name] = total
        }
    }

    /// The totals since the last drain.
    public static func drain() -> [String: Total] {
        state.withLock { state in
            let totals = state.totals
            state.totals = [:]
            return totals
        }
    }
}
#endif
