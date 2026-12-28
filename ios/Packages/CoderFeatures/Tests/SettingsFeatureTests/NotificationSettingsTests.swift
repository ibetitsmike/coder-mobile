import Foundation
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Notification settings")
struct NotificationSettingsTests {
    @Test func changingTheIntervalOnlyReschedulesThisAccount() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        var changes = 0
        let model = NotificationSettingsModel(
            scope: "one", defaults: defaults,
            requestAuthorization: { Issue.record("Requested permission"); return false },
            onChange: { _, _ in Issue.record("Changed categories") },
            onIntervalChange: { changes += 1 }
        )
        model.setInterval(.twoHours)
        model.setInterval(.twoHours)
        #expect(changes == 1)
        #expect(model.enabledCount == 0)
        #expect(NotificationSettingsModel(scope: "one", defaults: defaults, requestAuthorization: { false }).settings.interval == .twoHours)
        #expect(NotificationSettingsModel(scope: "two", defaults: defaults, requestAuthorization: { false }).settings.interval == .fifteenMinutes)
    }
}
