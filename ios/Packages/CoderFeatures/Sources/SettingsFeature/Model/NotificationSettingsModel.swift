import CoderNotifications
import Foundation
import Observation

/// Settings, This iPhone, Notifications (docs/10 screen 17, D21).
@MainActor
@Observable
public final class NotificationSettingsModel {
    public private(set) var settings: NotificationSettings
    /// The user declined notifications for Coder, or turned them off in
    /// the system's Settings.
    public private(set) var isDenied = false
    /// The server pushes the chat alerts (`PushRegistration.isActive`).
    public var isPushActive = false {
        didSet { if !isPushActive { pushTest = .idle } }
    }
    public private(set) var pushTest: PushTestState = .idle

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scope: String
    @ObservationIgnored private let requestAuthorization: @MainActor () async -> Bool
    @ObservationIgnored private let onChange: @MainActor (NotificationSettings, NotificationSettings) -> Void
    @ObservationIgnored private let onIntervalChange: @MainActor () -> Void
    @ObservationIgnored private let sendTestPush: @MainActor () async -> PushTestState

    /// `scope` is `NotificationSettings.scope` of the signed-in account.
    /// `requestAuthorization` asks once and then returns the user's answer.
    public init(
        scope: String,
        defaults: UserDefaults = .standard,
        requestAuthorization: @escaping @MainActor () async -> Bool,
        onChange: @escaping @MainActor (NotificationSettings, NotificationSettings) -> Void = { _, _ in },
        onIntervalChange: @escaping @MainActor () -> Void = {},
        sendTestPush: @escaping @MainActor () async -> PushTestState = { .failed(detail: nil) }
    ) {
        self.defaults = defaults
        self.scope = scope
        self.requestAuthorization = requestAuthorization
        self.onChange = onChange
        self.onIntervalChange = onIntervalChange
        self.sendTestPush = sendTestPush
        settings = NotificationSettings.load(from: defaults, scope: scope)
    }

    /// How many of screen 06's three kinds are on.
    public var enabledCount: Int {
        [settings.questions, settings.finishedTurns, settings.buildFailures].count { $0 }
    }

    public func setInterval(_ interval: NotificationSettings.Interval) {
        guard settings.interval != interval else { return }
        settings.interval = interval
        settings.save(to: defaults, scope: scope)
        onIntervalChange()
    }

    public func set(_ keyPath: WritableKeyPath<NotificationSettings, Bool>, _ isOn: Bool) {
        guard settings[keyPath: keyPath] != isOn else { return }
        let old = settings
        settings[keyPath: keyPath] = isOn
        settings.save(to: defaults, scope: scope)
        onChange(old, settings)
        if isOn { Task { await checkAuthorization() } }
    }

    /// Asks for permission when a kind is on; without one it never prompts.
    public func checkAuthorization() async {
        guard settings.notifiesAboutAnything || settings.completionSound else {
            isDenied = false
            return
        }
        let granted = await requestAuthorization()
        if isDenied == granted { isDenied = !granted }
    }

    /// "Send a test notification": the server's test route (web
    /// `Troubleshooting.tsx:15-21`).
    public func sendTest() async {
        guard pushTest != .sending else { return }
        pushTest = .sending
        let result = await sendTestPush()
        if isPushActive { pushTest = result }
    }
}

/// The test push row's state.
public enum PushTestState: Equatable, Sendable {
    case idle
    case sending
    case sent
    /// The server's detail, else its message (web `getErrorDetail`).
    case failed(detail: String?)
}
