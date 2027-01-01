import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite("Bottom bar")
struct BottomBarTests {
    private let titles = BottomBarTab.allCases.map(\.title)

    private func checkWidth(_ width: CGFloat, _ titles: [String]) {
        let layout = BottomBar.layout(width: width, titles: titles)
        #expect(abs(layout.strip + CGFloat(titles.count) * layout.tab + 8 - width) < 0.001)
    }

    private func titleWidth(_ title: String, at size: CGFloat) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)]).width
    }

    @Test func fourTabsAt402KeepTheirLabels() {
        let width: CGFloat = 402 - 32
        let layout = BottomBar.layout(width: width, titles: titles)
        #expect(abs(layout.label - 11) < 0.001)
        #expect(titles.allSatisfy { titleWidth($0, at: layout.label) <= layout.tab - 4 })
        #expect((79...80).contains(layout.strip))
        checkWidth(width, titles)
    }

    @Test func theStripShrinksBeforeTheLabels() {
        let wide: CGFloat = 375 - 32
        let wideLayout = BottomBar.layout(width: wide, titles: titles)
        #expect(wideLayout.strip == 76)
        #expect(wideLayout.label > 9.5 && wideLayout.label < 10.5)
        #expect(titles.allSatisfy { titleWidth($0, at: wideLayout.label) <= wideLayout.tab - 4 })
        checkWidth(wide, titles)

        let narrow: CGFloat = 320 - 32
        let narrowLayout = BottomBar.layout(width: narrow, titles: titles)
        #expect(narrowLayout.strip == 76)
        #expect(narrowLayout.label >= 7 && narrowLayout.label < 8)
        #expect(titles.allSatisfy { titleWidth($0, at: narrowLayout.label) <= narrowLayout.tab - 4 })
        checkWidth(narrow, titles)
    }

    @Test func threeTabsKeepTheWideStrip() {
        let width: CGFloat = 402 - 32
        let threeTitles = BottomBarTab.allCases.filter { $0 != .automations }.map(\.title)
        let layout = BottomBar.layout(width: width, titles: threeTitles)
        #expect(layout.strip == 96)
        #expect(abs(layout.label - 11) < 0.001)
        checkWidth(width, threeTitles)
    }

    @Test func theFigureLooksEvenly() {
        checkLook(4, [0.4, 0.6, 0.8, 1])
        checkLook(3, [0.4, 0.7, 1])
    }

    private func checkLook(_ count: Int, _ expected: [CGFloat]) {
        for index in expected.indices {
            #expect(abs(BottomBar.look(at: index, of: count) - expected[index]) < 0.001)
        }
    }
}
