import DesignKit
import Foundation
import Testing

@Suite("Offline line")
struct OfflineLineTests {
    let now = Date(timeIntervalSince1970: 1_780_000_000)

    @Test("No saved confirmation says Offline")
    func noSavedConfirmation() {
        #expect(OfflineLine.text(savedAt: nil, now: now) == "Offline.")
    }

    @Test("A saved confirmation includes the relative time")
    func savedTwoHoursAgo() {
        let savedAt = now.addingTimeInterval(-2 * 60 * 60)
        #expect(OfflineLine.text(savedAt: savedAt, now: now) == "Offline. Saved 2 hours ago.")
    }

    @Test("A one minute old confirmation uses the minute")
    func savedOneMinuteAgo() {
        let savedAt = now.addingTimeInterval(-60)
        #expect(OfflineLine.text(savedAt: savedAt, now: now) == "Offline. Saved 1 minute ago.")
    }

    @Test("59 seconds before gives the new text")
    func savedFiftyNineSecondsAgo() {
        let savedAt = now.addingTimeInterval(-59)
        #expect(OfflineLine.text(savedAt: savedAt, now: now) == "Offline. Saved less than a minute ago.")
    }

    @Test("The same instant gives the new text")
    func savedAtNow() {
        #expect(OfflineLine.text(savedAt: now, now: now) == "Offline. Saved less than a minute ago.")
    }

    @Test("A future confirmation gives the new text")
    func savedInFuture() {
        let savedAt = now.addingTimeInterval(60 * 60)
        #expect(OfflineLine.text(savedAt: savedAt, now: now) == "Offline. Saved less than a minute ago.")
    }
}
