import CoreGraphics
import Testing
@testable import DesignKit

@Suite("RegularBarLayout")
struct RegularBarLayoutTests {
    @Test("The tabs sit at the window's centre while both sides have room")
    func centred() {
        let origin = RegularBarLayout.centerOrigin(width: 919, leading: 92, center: 390, trailing: 196, spacing: 12)
        #expect(origin == 264.5)
    }

    @Test("A wide trailing side moves the tabs only as far as it needs")
    func pushedByTrailing() {
        let origin = RegularBarLayout.centerOrigin(width: 919, leading: 92, center: 390, trailing: 300, spacing: 12)
        #expect(origin == 217)
    }

    @Test("A wide leading side moves the tabs the other way")
    func pushedByLeading() {
        let origin = RegularBarLayout.centerOrigin(width: 919, leading: 300, center: 390, trailing: 44, spacing: 12)
        #expect(origin == 312)
    }

    @Test("Without room the tabs follow the leading side")
    func crowded() {
        let origin = RegularBarLayout.centerOrigin(width: 600, leading: 200, center: 390, trailing: 200, spacing: 12)
        #expect(origin == 212)
    }

    @Test("An empty side takes no spacing")
    func emptySide() {
        let origin = RegularBarLayout.centerOrigin(width: 500, leading: 0, center: 390, trailing: 0, spacing: 12)
        #expect(origin == 55)
    }
}

/// Widths measured in the opened Duo harness (glass buttons are 58 pt): the
/// Agents leading controls with both usage rings, a long search query, the
/// tabs with titles, icons only and as a menu, the two trailing buttons and
/// the plain status bar (144 pt). Rows are the window less 16 pt each side.
@Suite("RegularBarLayout placement")
struct RegularBarPlacementTests {
    let agentsLeading = RegularBarLayout.Leading.fixed(182)
    let searchLeading = RegularBarLayout.Leading(ideal: 456, minimum: 150)
    let tabs: [CGFloat] = [378, 158, 58]

    func place(
        window: CGFloat, leading: RegularBarLayout.Leading, statusBarInset: CGFloat, trailing: CGFloat = 128
    ) -> RegularBarLayout.Placement {
        let placement = RegularBarLayout.placement(
            width: window - 32, leading: leading, centerForms: tabs, trailing: trailing + statusBarInset, spacing: 12
        )
        #expect(placement.leadingWidth >= leading.minimum)
        #expect(placement.leadingWidth + 12 <= placement.centerX)
        #expect(placement.centerX + placement.centerWidth + 12 <= placement.trailingX)
        return placement
    }

    @Test("A full screen iPad centres the titled tabs")
    func iPad() {
        let placement = place(window: 1376, leading: agentsLeading, statusBarInset: 0)
        #expect(placement.centerWidth == 378)
        #expect(placement.centerX == 483)
    }

    @Test("The opened Duo's plain status bar keeps the titles")
    func plainStatusBar() {
        let placement = place(window: 951, leading: agentsLeading, statusBarInset: 144)
        #expect(placement.centerWidth == 378)
        #expect(placement.leadingWidth == 182)
    }

    @Test("The narrowest regular window fits both usage rings")
    func usageRingsNarrowest() {
        _ = place(
            window: ShellLayout.minimumRegularWidth, leading: .fixed(44), statusBarInset: 0,
            trailing: 44 * 5 + 12 * 4
        )
    }

    @Test("The opened Duo fits both usage rings beside the status bar")
    func usageRingsOpenedDuo() {
        _ = place(
            window: 951, leading: .fixed(44), statusBarInset: 144,
            trailing: 44 * 5 + 12 * 4
        )
    }

    @Test("A Live Activity in a wide window still leaves room for the titles")
    func liveActivityWideWindow() {
        let placement = place(window: 1000, leading: agentsLeading, statusBarInset: 210)
        #expect(placement.centerWidth == 378)
    }

    @Test("A Live Activity on a 904 pt Duo drops the titles, not the controls")
    func liveActivity() {
        let placement = place(window: 904, leading: agentsLeading, statusBarInset: 247)
        #expect(placement.centerWidth == 158)
        #expect(placement.leadingWidth == 182)
    }

    @Test("Without room for the icons the tabs become one menu")
    func menu() {
        let placement = place(window: 904, leading: agentsLeading, statusBarInset: 400)
        #expect(placement.centerWidth == 58)
    }

    @Test("A long search query truncates as before and keeps the titles")
    func searchQuery() {
        let placement = place(window: 951, leading: searchLeading, statusBarInset: 144)
        #expect(placement.centerWidth == 378)
        #expect(placement.leadingWidth == 245)
    }

    @Test("With a Live Activity the titles go before the query gets shorter than its minimum")
    func searchQueryLiveActivity() {
        let placement = place(window: 904, leading: searchLeading, statusBarInset: 247)
        #expect(placement.centerWidth == 158)
        #expect(placement.leadingWidth == 315)
    }
}

@Suite("RegularSidebar")
struct RegularSidebarTests {
    @Test func fitsContentBeforeShrinkingTheInspectorBelowItsMinimum() {
        #expect(RegularSidebar.width(420, in: 1100, inspector: true) == 420)
        #expect(RegularSidebar.width(420, in: 1120, inspector: true) == 340)
        #expect(RegularSidebar.width(420, in: 1120, inspector: false) == 420)
        #expect(RegularSidebar.width(420, in: 1376, inspector: true) == 420)
    }

    @Test func respectsDragLimitsAndNarrowWindows() {
        #expect(RegularSidebar.width(600, in: 1376, inspector: true) == 480)
        #expect(RegularSidebar.width(120, in: 1024, inspector: false) == 280)
        #expect(RegularSidebar.width(320, in: 700, inspector: true) == 280)
        #expect(RegularSidebar.width(480, in: 780, inspector: false) == 300)
    }
}
