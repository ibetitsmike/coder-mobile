import Foundation

/// Decides when a pause ends what the user is saying: the transcript has
/// not changed for the pause length.
public struct VoiceEndpointer: Hashable, Sendable {
    public typealias Instant = ContinuousClock.Instant

    /// nil waits for a tap on Send.
    public var pause: Duration?
    public private(set) var text = ""
    public private(set) var deadline: Instant?

    public init(pause: Duration?) {
        self.pause = pause
    }

    public mutating func heard(_ transcript: String, at now: Instant) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != text else { return }
        text = trimmed
        deadline = trimmed.isEmpty ? nil : pause.map { now + $0 }
    }

    public func isDue(at now: Instant) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    public mutating func reset() {
        text = ""
        deadline = nil
    }
}
