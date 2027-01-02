import Testing
import UIKit
@testable import CoderApp

extension DemoShellTests {
@MainActor
@Suite("The edge swipe on the pages of the regular layout", .serialized)
struct BackSwipeTests {
    private struct Screen {
        let window: UIWindow
        let stack = UINavigationController(rootViewController: UIViewController())
        let swipe: UIGestureRecognizer
        let system: (any UIGestureRecognizerDelegate)?

        @MainActor
        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.rootViewController = stack
            window.makeKeyAndVisible()
            swipe = try #require(stack.interactivePopGestureRecognizer)
            system = swipe.delegate
        }

        @MainActor
        func push() -> UIViewController {
            let page = UIViewController()
            stack.pushViewController(page, animated: false)
            stack.view.layoutIfNeeded()
            return page
        }

        @MainActor
        func add(_ step: BackSwipe.Step?, to page: UIViewController) -> BackSwipe.Page {
            let view = BackSwipe.Page()
            view.step = step
            page.view.addSubview(view)
            view.update()
            return view
        }

        @MainActor var begins: Bool? { swipe.delegate?.gestureRecognizerShouldBegin?(swipe) }
    }

    @Test func aPageOverAnotherGoesBackAndTheFirstPageDoesNot() throws {
        let screen = try Screen()
        defer { screen.window.isHidden = true }
        let root = try #require(screen.stack.viewControllers.first)
        screen.stack.view.layoutIfNeeded()
        let first = screen.add(.goesBack, to: root)
        #expect(screen.begins == false)
        first.removeFromSuperview()
        #expect(screen.swipe.delegate === screen.system)

        let page = screen.add(.goesBack, to: screen.push())
        #expect(screen.begins == true)
        page.removeFromSuperview()
        #expect(screen.swipe.delegate === screen.system)
    }

    @Test func fullSizeComesFirst() throws {
        let screen = try Screen()
        defer { screen.window.isHidden = true }
        let chat = screen.push()
        _ = screen.add(.goesBack, to: chat)
        var left = 0
        let panel = screen.add(.leavesFullSize { left += 1 }, to: chat)
        #expect(screen.begins == false)
        #expect(left == 1)
        #expect(screen.stack.interactiveContentPopGestureRecognizer?.isEnabled == false)

        panel.step = nil
        panel.update()
        #expect(screen.begins == true)
        #expect(left == 1)
        #expect(screen.stack.interactiveContentPopGestureRecognizer?.isEnabled == true)
    }

    @Test func onlyThePageOnTopHasASay() throws {
        let screen = try Screen()
        defer { screen.window.isHidden = true }
        var left = 0
        _ = screen.add(.leavesFullSize { left += 1 }, to: screen.push())
        _ = screen.add(.goesBack, to: screen.push())
        #expect(screen.begins == true)
        #expect(left == 0)
    }

    @Test func aPageWithoutAStepLeavesTheSwipeToTheSystem() throws {
        let screen = try Screen()
        defer { screen.window.isHidden = true }
        _ = screen.add(nil, to: screen.push())
        #expect(screen.swipe.delegate === screen.system)
    }
}
}
