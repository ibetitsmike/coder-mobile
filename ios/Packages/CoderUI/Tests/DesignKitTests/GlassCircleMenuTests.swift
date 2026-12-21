@testable import DesignKit
import SwiftUI
import Testing
import UIKit

/// A tap anywhere in the round button opens the menu, not only one on the
/// glyph: the view that carries the menu's interaction fills the circle.
@Suite("Glass circle menu")
@MainActor
struct GlassCircleMenuTests {
    @Test
    func theMenuOpensFromTheWholeCircle() async throws {
        let host = UIHostingController(rootView: GlassCircleMenu { Button("Delete") {} })
        let window = menuWindow()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var menuView: UIView?
        for _ in 0..<30 {
            host.view.layoutIfNeeded()
            menuView = firstView(in: host.view) { view in
                view.interactions.contains { $0 is UIContextMenuInteraction }
            }
            if menuView != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let view = try #require(menuView)
        #expect(view.bounds.width >= CoderMetrics.touchTarget)
        #expect(view.bounds.height >= CoderMetrics.touchTarget)
        let centre = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
        let beside = window.hitTest(CGPoint(x: centre.x + 15, y: centre.y), with: nil)
        #expect(beside?.isDescendant(of: view) == true)
    }

    private func firstView(in root: UIView, where matches: (UIView) -> Bool) -> UIView? {
        if matches(root) { return root }
        for subview in root.subviews {
            if let found = firstView(in: subview, where: matches) { return found }
        }
        return nil
    }
}

/// Tests run without a scene to give a window.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private func menuWindow() -> UIWindow {
    UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
}
