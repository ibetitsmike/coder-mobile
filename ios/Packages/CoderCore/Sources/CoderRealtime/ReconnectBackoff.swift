import Foundation

/// The web's shared reconnect backoff (`reconnectingWebSocket.ts:33-46`,
/// `:152-202`; docs/05 section 6.1).
public struct ReconnectBackoff: Sendable, Equatable {
    public var baseMilliseconds: Double
    public var factor: Double
    public var maxMilliseconds: Double
    public var jitter: Double

    public init(baseMilliseconds: Double = 1000, factor: Double = 2, maxMilliseconds: Double = 10_000, jitter: Double = 0.3) {
        self.baseMilliseconds = baseMilliseconds
        self.factor = factor
        self.maxMilliseconds = maxMilliseconds
        self.jitter = jitter
    }

    /// The delay before retry `attempt` (1-based). `unitRandom` is in 0...1
    /// and picks the jitter offset in `-jitter...jitter`.
    public func delayMilliseconds(attempt: Int, unitRandom: Double) -> Int {
        let raw = baseMilliseconds * pow(factor, Double(max(1, attempt) - 1))
        let capped = min(raw, maxMilliseconds)
        let offset = (unitRandom * 2 - 1) * jitter
        let jittered = (capped * (1 + offset)).rounded()
        return Int(min(jittered, maxMilliseconds))
    }
}

/// `ReconnectSchedule` (`reconnectingWebSocket.ts:53-57`): which retry is
/// next, how long until it, and when it fires.
public struct ReconnectSchedule: Sendable, Hashable {
    public var attempt: Int
    public var delayMilliseconds: Int
    public var retryingAt: Date
    /// The attempt got no answer at all: the socket never opened and there was no HTTP status.
    public var isUnreachable: Bool

    public init(attempt: Int, delayMilliseconds: Int, retryingAt: Date, isUnreachable: Bool = false) {
        self.attempt = attempt
        self.delayMilliseconds = delayMilliseconds
        self.retryingAt = retryingAt
        self.isUnreachable = isUnreachable
    }
}
