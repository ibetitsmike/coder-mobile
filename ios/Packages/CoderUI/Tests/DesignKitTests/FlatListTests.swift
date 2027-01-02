@testable import DesignKit
import Foundation
import Testing

@Suite("Flat lists")
struct FlatListTests {
    private func widths(_ ideal: [CGFloat], _ ranks: [RowDetailRank], in width: CGFloat) -> [CGFloat?] {
        DetailLine.widths(ideal: ideal, ranks: ranks, width: width, spacing: 8)
    }

    @Test("The text is cut first, then the name")
    func theTextGoesFirst() {
        let ranks: [RowDetailRank] = [.name, .fixed, .text]
        #expect(widths([80, 60, 200], ranks, in: 400) == [80, 60, 200])
        #expect(widths([80, 60, 200], ranks, in: 256) == [80, 60, 100])
        // No room for more than an ellipsis.
        #expect(widths([80, 60, 200], ranks, in: 170) == [80, 60, nil])
        #expect(widths([80, 60, 200], ranks, in: 118) == [50, 60, nil])
    }

    @Test("The age of a row: minutes, hours, days up to 30, then the date")
    func rowAges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 12)))
        func age(_ seconds: TimeInterval) -> String {
            rowAge(now.addingTimeInterval(-seconds), now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        }
        #expect(age(5) == "now")
        #expect(age(59 * 60) == "59m")
        #expect(age(5 * 3_600) == "5hr")
        #expect(age(8 * 86_400) == "8d")
        #expect(age(30 * 86_400) == "30d")
        #expect(age(31 * 86_400) == "Feb 17")
        #expect(age(100 * 86_400) == "Dec 10, 2025")
    }

    @Test("The logo goes when the title needs its room, and for the demo's badge")
    func theLogoGoesFirst() {
        let room = PageHeader.leadingRoom(windowWidth: 390, buttons: 2)
        #expect(PageHeader.showsLogo(titleWidth: 112, room: room, isDemo: false))
        #expect(!PageHeader.showsLogo(titleWidth: 112, room: room, isDemo: true))
        #expect(!PageHeader.showsLogo(titleWidth: 112, room: PageHeader.leadingRoom(windowWidth: 320, buttons: 2), isDemo: false))
        #expect(PageHeader.leadingRoom(windowWidth: 320, buttons: 0) > PageHeader.leadingRoom(windowWidth: 320, buttons: 1))
    }
}
