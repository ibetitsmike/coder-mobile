import DesignKit
import SwiftUI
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

    @Test func fourTabsAt402NearlyKeepTheirLabels() {
        let width: CGFloat = 402 - 32
        let layout = BottomBar.layout(width: width, titles: titles)
        #expect(layout.label > 10.5)
        #expect(titles.allSatisfy { titleWidth($0, at: layout.label) <= layout.tab - 4 })
        #expect(layout.strip == 76)
        checkWidth(width, titles)
    }

    @Test func theStripShrinksBeforeTheLabels() {
        let wide: CGFloat = 375 - 32
        let wideLayout = BottomBar.layout(width: wide, titles: titles)
        #expect(wideLayout.strip == 76)
        #expect(wideLayout.label > 9 && wideLayout.label < 10)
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

    @Test(arguments: [false, true], [false, true])
    func theFigureStandsUpUnlessOnlyTheLayoutChanges(isChangingLayout: Bool, needsYou: Bool) async throws {
        // Every movement ends at its first pause.
        let motion = CoderFigureMotion(sleep: { _ in try await Task.sleep(for: .seconds(60)) })
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear
            .modifier(FigureLife(motion: motion, needsYou: needsYou))
            .environment(\.isChangingLayout, isChangingLayout))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<200 where motion.standing == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(motion.standing == (isChangingLayout ? 1 : -0.12))
        try await Task.sleep(for: .milliseconds(200))
        #expect(motion.standing == (isChangingLayout ? 1 : -0.12))
    }
}
