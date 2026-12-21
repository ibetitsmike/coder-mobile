import Foundation
import Testing
@testable import CoderNotifications

@MainActor
struct NotificationScheduleTests {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let start = Date(timeIntervalSince1970: 1000)

    @Test(arguments: [15, 30, 60, 120])
    func relaunchAndMissedWindows(minutes: Int) throws {
        let interval = try #require(NotificationSettings.Interval(rawValue: minutes))
        let schedule = NotificationSchedule(scope: "A", defaults: defaults)
        NotificationSettings(interval: interval).save(to: defaults, scope: "A")
        #expect(NotificationSettings.load(from: defaults, scope: "A").interval == interval)
        let first = start.addingTimeInterval(TimeInterval(minutes * 60))
        #expect(schedule.due(for: interval, now: start) == first)
        let restored = NotificationSchedule(scope: "A", defaults: defaults)
        #expect(!restored.claim(interval, now: first.addingTimeInterval(-1)))
        let wake = first.addingTimeInterval(86400)
        #expect(restored.claim(interval, now: wake))
        #expect(!schedule.claim(interval, now: wake))
        #expect(schedule.due(for: interval, now: wake) == wake.addingTimeInterval(interval.seconds))
    }

    @Test func editsRespectBackoffAndOtherAccounts() {
        let a = NotificationSchedule(scope: "A", defaults: defaults)
        let b = NotificationSchedule(scope: "B", defaults: defaults)
        defaults.set(17, forKey: "notifications.A.interval")
        #expect(NotificationSettings.load(from: defaults, scope: "A").interval == .fifteenMinutes)
        #expect(NotificationSettings.load(from: defaults, scope: "B").interval == .fifteenMinutes)
        #expect(a.due(for: .oneHour, now: start) == start.addingTimeInterval(3600))
        let now = start.addingTimeInterval(1000)
        #expect(a.claim(.fifteenMinutes, now: now))
        #expect(a.due(for: .twoHours, now: now) == now.addingTimeInterval(7200))
        a.deferUntil(now.addingTimeInterval(4000))
        #expect(a.due(for: .thirtyMinutes, now: now) == now.addingTimeInterval(4000))
        #expect(b.due(for: .fifteenMinutes, now: now) == now.addingTimeInterval(900))
        let first = a.deliveryID(), second = b.deliveryID()
        #expect(first != second)
        a.remove()
        #expect(a.identifier == nil)
        #expect(a.deliveryID() != first)
        #expect(b.identifier == second)
        #expect(a.due(for: .fifteenMinutes, now: now) == now.addingTimeInterval(900))
    }
}
