import Foundation

/// What this device notifies about for one account (screen 06, D21).
/// Everything is off until the user turns it on, as "Not Now" leaves it.
public struct NotificationSettings: Hashable, Sendable {
    public enum Interval: Int, CaseIterable, Sendable {
        case fifteenMinutes = 15, thirtyMinutes = 30, oneHour = 60, twoHours = 120

        public var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    }

    public var interval: Interval = .fifteenMinutes
    /// "An agent asks a question".
    public var questions: Bool
    /// "An agent finishes a turn".
    public var finishedTurns: Bool
    /// "A workspace build fails", "Or an agent hits an error" in screen 06.
    public var buildFailures: Bool
    /// The completion sound (docs/07 section 9.1), off by default like the web's.
    public var completionSound: Bool
    /// "An agent works": a Live Activity, on by default as iOS asks about it
    /// on the Lock Screen.
    public var workingChats: Bool

    public init(questions: Bool = false, finishedTurns: Bool = false, buildFailures: Bool = false, completionSound: Bool = false, workingChats: Bool = true, interval: Interval = .fifteenMinutes) {
        self.interval = interval
        self.questions = questions
        self.finishedTurns = finishedTurns
        self.buildFailures = buildFailures
        self.completionSound = completionSound
        self.workingChats = workingChats
    }

    public var agentErrors: Bool { buildFailures }
    public var notifiesAboutChats: Bool { questions || finishedTurns || agentErrors }
    public var notifiesAboutAnything: Bool { notifiesAboutChats || buildFailures }

    /// Device preferences are kept per deployment and user.
    public static func scope(deployment: String, userID: String) -> String {
        "\(deployment).\(userID)"
    }

    private static func key(_ name: String, _ scope: String) -> String {
        "notifications.\(scope).\(name)"
    }

    public static func load(from defaults: UserDefaults = .standard, scope: String) -> NotificationSettings {
        NotificationSettings(
            questions: defaults.bool(forKey: key("questions", scope)),
            finishedTurns: defaults.bool(forKey: key("finishedTurns", scope)),
            buildFailures: defaults.bool(forKey: key("buildFailures", scope)),
            completionSound: defaults.bool(forKey: key("completionSound", scope)),
            workingChats: defaults.object(forKey: key("workingChats", scope)) as? Bool ?? true,
            interval: Interval(rawValue: defaults.integer(forKey: key("interval", scope))) ?? .fifteenMinutes
        )
    }

    public func save(to defaults: UserDefaults = .standard, scope: String) {
        defaults.set(interval.rawValue, forKey: Self.key("interval", scope))
        defaults.set(questions, forKey: Self.key("questions", scope))
        defaults.set(finishedTurns, forKey: Self.key("finishedTurns", scope))
        defaults.set(buildFailures, forKey: Self.key("buildFailures", scope))
        defaults.set(completionSound, forKey: Self.key("completionSound", scope))
        defaults.set(workingChats, forKey: Self.key("workingChats", scope))
    }

    public static func remove(from defaults: UserDefaults, scope: String) {
        for name in ["interval", "questions", "finishedTurns", "buildFailures", "completionSound", "workingChats"] {
            defaults.removeObject(forKey: key(name, scope))
        }
    }
}
