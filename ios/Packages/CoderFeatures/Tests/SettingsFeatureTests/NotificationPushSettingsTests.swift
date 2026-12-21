import Foundation
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Notification settings while the server pushes")
struct NotificationPushSettingsTests {
    func model(_ result: PushTestState) -> NotificationSettingsModel {
        NotificationSettingsModel(
            scope: UUID().uuidString,
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            requestAuthorization: { true },
            sendTestPush: { result }
        )
    }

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

    @Test("The test push reports the server's answer")
    func testPush() async {
        let sent = model(.sent)
        sent.isPushActive = true
        await sent.sendTest()
        #expect(sent.pushTest == .sent)

        let failed = model(.failed(detail: "400 BadDeviceToken"))
        failed.isPushActive = true
        await failed.sendTest()
        #expect(failed.pushTest == .failed(detail: "400 BadDeviceToken"))
    }

    @Test("Push turning off clears the test row's state")
    func pushOff() async {
        let model = model(.sent)
        model.isPushActive = true
        await model.sendTest()
        model.isPushActive = false
        #expect(model.pushTest == .idle)
    }
}
