import Foundation
import Testing
import DesignKit

@Suite("Short relative time")
struct RelativeTimeTests {
    @Test("shortRelativeTime follows the web's truncated boundaries")
    func shortRelativeTimeBoundaries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(ISO8601DateFormatter().date(from: "2026-06-15T12:00:00Z"))
        func at(_ seconds: TimeInterval) -> String {
            shortRelativeTime(now.addingTimeInterval(-seconds), now: now, calendar: calendar)
        }
        #expect(at(0) == "now")
        #expect(at(59) == "now")
        #expect(at(60) == "1m")
        #expect(at(59 * 60) == "59m")
        #expect(at(3_600) == "1h")
        #expect(at(23 * 3_600) == "23h")
        #expect(at(86_400) == "1d")
        #expect(at(6 * 86_400) == "6d")
        #expect(at(7 * 86_400) == "1w")
        #expect(at(4 * 7 * 86_400) == "4w")
        #expect(at(5 * 7 * 86_400) == "1mo")
        #expect(at(11 * 30 * 86_400) == "10mo")
        #expect(at(365 * 86_400) == "1y")
    }
}
