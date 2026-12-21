import Foundation

/// The first eligible date is anchored once, not on every launch. Only a
/// background attempt moves the anchor, even if it fails to read a snapshot.
@MainActor
public struct NotificationSchedule {
    private let defaults: UserDefaults
    private let prefix: String

    public init(scope: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        prefix = "notifications.\(scope)."
    }

    public func due(for interval: NotificationSettings.Interval, now: Date) -> Date {
        let anchor: Date
        if let saved = defaults.object(forKey: prefix + "attempt") as? Date ?? defaults.object(forKey: prefix + "enabled") as? Date {
            anchor = saved
        } else {
            defaults.set(now, forKey: prefix + "enabled")
            anchor = now
        }
        let retry = defaults.object(forKey: prefix + "retry") as? Date
        return max(anchor.addingTimeInterval(interval.seconds), retry ?? .distantPast)
    }

    public func claim(_ interval: NotificationSettings.Interval, now: Date) -> Bool {
        guard due(for: interval, now: now) <= now else { return false }
        defaults.set(now, forKey: prefix + "attempt")
        defaults.removeObject(forKey: prefix + "retry")
        return true
    }

    public func deferUntil(_ date: Date) {
        defaults.set(date, forKey: prefix + "retry")
    }

    /// Each installation and sign-in gets an opaque notification namespace.
    public var identifier: String? { defaults.string(forKey: prefix + "identifier") }

    public func deliveryID() -> String {
        if let identifier { return identifier }
        let id = UUID().uuidString
        defaults.set(id, forKey: prefix + "identifier")
        return id
    }

    /// After switching servers a new notifier has no live PushRegistration.
    /// Preserve the last confirmed window so it cannot replay a pushed turn.
    func endedPush(start: Date, end: Date) {
        guard identifier != nil else { return }
        defaults.set([start, end], forKey: prefix + "pushWindow")
    }

    func wasPushed(at date: Date) -> Bool {
        guard let window = defaults.array(forKey: prefix + "pushWindow") as? [Date], window.count == 2 else { return false }
        return window[0] <= date && date < window[1]
    }

    public func remove() {
        for key in ["enabled", "attempt", "retry", "identifier", "pushWindow", "memory", "questions", "finishedTurns", "buildFailures", "completionSound", "interval"] {
            defaults.removeObject(forKey: prefix + key)
        }
    }
}
