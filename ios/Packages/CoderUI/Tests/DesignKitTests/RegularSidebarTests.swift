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

    /// The rail moves a chat that fills its pane by its own width, and one in the middle of a wide pane by half of it.
    @Test(arguments: [(951, 84, 88), (1210, 72, 75), (1800, 72, 44)] as [(CGFloat, CGFloat, CGFloat)])
    func theDetailStartsBesideTheListOrInTheMiddle(window: CGFloat, column: CGFloat, travel: CGFloat) {
        let closed = RegularSidebar.detailEdge(360, in: window, trailing: column)
        #expect(RegularSidebar.detailEdge(88 + 360, in: window, trailing: column) - closed == travel)
    }

    /// "Show list" with a closed rail: the rail goes as the list comes. The edges are those of a window of 1210 pt.
    @Test func theDetailStartsWhereItWasWhenRailAndListChangeTogether() {
        func edge(_ leading: CGFloat) -> CGFloat { RegularSidebar.detailEdge(leading, in: 1210, trailing: 72) }
        let edges = DetailEdges(alone: edge(0), besideRail: edge(88), besideList: edge(360), besideBoth: edge(448))
        #expect(edges == DetailEdges(alone: 193, besideRail: 237, besideList: 373, besideBoth: 448))
        #expect(edges.edge(rail: 1, list: 0) == 237)
        #expect(edges.edge(rail: 0, list: 1) == 373)
        // One alone moves in a straight line.
        #expect(edges.edge(rail: 0.5, list: 1) == 410.5)
        let way = stride(from: CGFloat(0), through: 1, by: 0.1).map { edges.edge(rail: 1 - $0, list: $0) }
        #expect(way == way.sorted())
    }
}
