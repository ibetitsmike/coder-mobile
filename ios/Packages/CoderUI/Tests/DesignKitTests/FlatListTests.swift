@testable import DesignKit
import Foundation
import SwiftUI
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
    @MainActor func theLogoGoesFirst() {
        let room = HeaderRow.leadingRoom(windowWidth: 390, buttons: 2)
        #expect(HeaderRow.showsLogo(titleWidth: 112, room: room, isDemo: false))
        #expect(!HeaderRow.showsLogo(titleWidth: 112, room: room, isDemo: true))
        #expect(!HeaderRow.showsLogo(titleWidth: 112, room: HeaderRow.leadingRoom(windowWidth: 320, buttons: 2), isDemo: false))
        #expect(HeaderRow.leadingRoom(windowWidth: 320, buttons: 0) > HeaderRow.leadingRoom(windowWidth: 320, buttons: 1))
    }

    // The regions are what a Duo reports for its clock and signs.
    @Test("Beside the status bar the title stands in the row only where the longest one fits")
    @MainActor func theTitleBesideTheStatusBar() {
        let places = ["Agents", "Projects", "Automations", "Workspaces"]
        func isBelow(_ width: CGFloat, _ occlusions: [CGRect], badge: CGFloat = 0, text: DynamicTypeSize = .large) -> Bool {
            HeaderRow.titleIsBelow(
                longestTitle: places.map { HeaderRow.width(of: $0, textSize: text) }.max() ?? 0, badge: badge,
                statusBarRowEnd: StatusBarRow.end(windowWidth: width, occlusions: occlusions)
            )
        }
        let upright = [CGRect(x: 525, y: 0, width: 144, height: 82)]
        let closed = [CGRect(x: 399.7, y: 29.3, width: 37, height: 37), CGRect(x: 266, y: 0, width: 200, height: 82)]
        #expect(!isBelow(669, upright))
        #expect(!isBelow(669, upright, badge: 80))
        #expect(!isBelow(669, upright, text: .accessibility5))
        #expect(isBelow(466, closed))
        #expect(isBelow(466, closed, text: .accessibility5))
        // A row that ends where the title alone fits, but not with the badge or larger text.
        let between = [CGRect(x: 340, y: 0, width: 126, height: 82)]
        #expect(!isBelow(466, between))
        #expect(isBelow(466, between, badge: 80))
        #expect(isBelow(466, between, text: .accessibility5))
        // Turned to its side, the closed Duo has the camera at the start of the row.
        #expect(isBelow(678, [CGRect(x: 0, y: 0, width: 84, height: 82)]))
        #expect(isBelow(466, []))
    }

    @Test("What was read in another width does not count")
    func aStaleRowEnd() {
        let row = StatusBarRow(windowWidth: 669, end: 525)
        #expect(row.end(in: 669) == 525)
        #expect(row.end(in: 466) == nil)
    }
}
