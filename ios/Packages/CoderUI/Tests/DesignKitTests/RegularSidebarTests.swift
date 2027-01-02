import CoreGraphics
import Testing
@testable import DesignKit

@Suite("RegularSidebar")
struct RegularSidebarTests {
    /// The opened Duo, both iPads in portrait and the 11 inch iPad in landscape, then the 13 inch iPad in landscape.
    @Test(arguments: [(951, true), (834, true), (1032, true), (1210, true), (1239, true), (1240, false), (1376, false)] as [(CGFloat, Bool)])
    func thePanelReplacesTheListWithoutRoomForThreePanes(window: CGFloat, replaces: Bool) {
        #expect(PaneMetrics.panelReplacesList(in: window) == replaces)
    }

    @Test func aDockedPanelAndTheChatKeepTheirMinimumBesideTheList() {
        #expect(RegularSidebar.width(480, in: 1240, besides: 160, inspector: true) == 360)
        #expect(RegularSidebar.width(480, in: 1376, besides: 160, inspector: true) == 480)
        #expect(RegularSidebar.width(480, in: 1240, besides: 160, inspector: false) == 480)
    }

    @Test func aPanelThatReplacesTheListLeavesItsWidth() {
        #expect(RegularSidebar.width(400, in: 951, besides: 172, inspector: true) == RegularSidebar.width(400, in: 951, besides: 172, inspector: false))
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
