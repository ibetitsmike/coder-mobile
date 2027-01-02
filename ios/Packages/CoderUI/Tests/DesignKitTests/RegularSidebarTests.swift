import Testing
@testable import DesignKit

@Suite("RegularSidebar")
struct RegularSidebarTests {
    @Test func fitsContentBeforeShrinkingTheInspectorBelowItsMinimum() {
        #expect(RegularSidebar.width(420, in: 1100, inspector: true) == 420)
        #expect(RegularSidebar.width(480, in: 1120, inspector: true) == 460)
        #expect(RegularSidebar.width(420, in: 1120, inspector: false) == 420)
        #expect(RegularSidebar.width(420, in: 1376, inspector: true) == 420)
    }

    @Test func respectsDragLimitsAndNarrowWindows() {
        #expect(RegularSidebar.width(600, in: 1376, inspector: true) == 480)
        #expect(RegularSidebar.width(120, in: 1024, inspector: false) == RegularSidebar.minimumWidth)
        #expect(RegularSidebar.width(320, in: 600, inspector: false) == RegularSidebar.minimumWidth)
        #expect(RegularSidebar.width(480, in: 780, inspector: false) == 420)
    }

    @Test func theRailAndTheColumnTakeTheirRoomFirst() {
        #expect(RegularSidebar.width(480, in: 951, besides: 88 + 84, inspector: false) == 419)
        #expect(RegularSidebar.width(480, in: 951, besides: 84, inspector: false) == 480)
    }
}
