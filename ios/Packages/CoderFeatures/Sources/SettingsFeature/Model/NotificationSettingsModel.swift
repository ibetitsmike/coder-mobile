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
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scope: String
    @ObservationIgnored private let requestAuthorization: @MainActor () async -> Bool
    @ObservationIgnored private let onChange: @MainActor (NotificationSettings, NotificationSettings) -> Void
    @ObservationIgnored private let onIntervalChange: @MainActor () -> Void

    /// `scope` is `NotificationSettings.scope` of the signed-in account.
    /// `requestAuthorization` asks once and then returns the user's answer.
    public init(
        scope: String,
        defaults: UserDefaults = .standard,
        requestAuthorization: @escaping @MainActor () async -> Bool,
        onChange: @escaping @MainActor (NotificationSettings, NotificationSettings) -> Void = { _, _ in },
        onIntervalChange: @escaping @MainActor () -> Void = {}
    ) {
        self.defaults = defaults
        self.scope = scope
        self.requestAuthorization = requestAuthorization
        self.onChange = onChange
        self.onIntervalChange = onIntervalChange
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
}
