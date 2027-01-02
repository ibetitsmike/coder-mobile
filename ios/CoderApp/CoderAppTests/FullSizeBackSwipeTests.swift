import Testing
import UIKit
@testable import CoderApp

extension DemoShellTests {
@MainActor
@Suite("The edge swipe over a panel at full size", .serialized)
struct FullSizeBackSwipeTests {
    @MainActor
    private final class Page {
        let controller = UIViewController()
        let holder = FullSizeBackSwipe.Holder()
        var left = 0

        init() {
            holder.leave = { [weak self] in self?.left += 1 }
            controller.view.addSubview(holder)
        }

        func setFull(_ isFull: Bool) {
            holder.isFull = isFull
            holder.update()
        }
    }

    @MainActor
    private final class Screen {
        let window: UIWindow
        let stack = UINavigationController(rootViewController: UIViewController())
        let swipe: UIGestureRecognizer
        let own: any UIGestureRecognizerDelegate

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.rootViewController = stack
            window.makeKeyAndVisible()
            stack.view.layoutIfNeeded()
            swipe = try #require(stack.interactivePopGestureRecognizer)
            own = try #require(swipe.delegate)
        }

        /// Animated, since both pages are then in the window for a while. `during` runs in that time.
        func move(during check: () -> Void = {}, _ change: () -> Void) async throws {
            change()
            stack.view.layoutIfNeeded()
            check()
            for _ in 0..<100 where stack.transitionCoordinator != nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(stack.transitionCoordinator == nil)
        }

        func push(_ page: Page) {
            stack.pushViewController(page.controller, animated: false)
            stack.view.layoutIfNeeded()
        }

        var begins: Bool? { swipe.delegate?.gestureRecognizerShouldBegin?(swipe) }
        var isTheStacksOwn: Bool { swipe.delegate === own && stack.interactiveContentPopGestureRecognizer?.isEnabled == true }
    }

    @Test func itOnlyLeavesFullSizeAndIsTheStacksAgainAfterwards() throws {
        let screen = try Screen(), chat = Page()
        defer { screen.window.isHidden = true }
        screen.push(chat)
        #expect(screen.isTheStacksOwn)

        chat.setFull(true)
        #expect(screen.begins == false)
        #expect(chat.left == 1)
        #expect(screen.stack.interactiveContentPopGestureRecognizer?.isEnabled == false)
        chat.setFull(false)
        #expect(screen.isTheStacksOwn)

        chat.setFull(true)
        chat.holder.removeFromSuperview()
        #expect(screen.isTheStacksOwn)
        #expect(screen.stack.viewControllers.count == 2)
    }

    @Test func aPageThatOpensTakesTheSwipeAndTheOneBelowGetsItBack() async throws {
        let screen = try Screen(), a = Page(), b = Page()
        defer { screen.window.isHidden = true }
        screen.push(a)
        a.setFull(true)
        b.setFull(true)
        try await screen.move(during: { #expect(a.holder.window != nil && b.holder.window != nil) }) {
            screen.stack.pushViewController(b.controller, animated: true)
        }
        #expect(a.holder.window == nil)
        #expect(screen.begins == false)
        #expect(b.left == 1 && a.left == 0)
        b.setFull(false)
        #expect(screen.isTheStacksOwn)

        try await screen.move { screen.stack.popViewController(animated: true) }
        #expect(screen.begins == false)
        #expect(a.left == 1 && b.left == 1)
        a.setFull(false)
        #expect(screen.isTheStacksOwn)
    }

    @Test func aPageThatComesBackBeforeTheOtherLeavesGivesTheSwipeBackToo() async throws {
        let screen = try Screen(), a = Page(), b = Page()
        defer { screen.window.isHidden = true }
        screen.push(a)
        a.setFull(true)
        screen.push(b)
        b.setFull(true)
        try await screen.move(during: { #expect(a.holder.window != nil && b.holder.window != nil) }) {
            screen.stack.popViewController(animated: true)
        }
        #expect(screen.begins == false)
        #expect(a.left == 1 && b.left == 0)
        a.setFull(false)
        #expect(screen.isTheStacksOwn)
    }

    @Test func aPageOverAnotherGoesBackAndTheFirstPageDoesNot() throws {
        let screen = try Screen(), chat = Page()
        defer { screen.window.isHidden = true }
        func back() -> FullSizeBackSwipe.Holder {
            let holder = FullSizeBackSwipe.Holder()
            holder.goesBack = true
            return holder
        }
        let first = back(), over = back()
        try #require(screen.stack.viewControllers.first).view.addSubview(first)
        #expect(screen.begins == false)
        screen.push(chat)
        chat.controller.view.addSubview(over)
        #expect(screen.begins == true)
        #expect(screen.stack.interactiveContentPopGestureRecognizer?.isEnabled == true)

        chat.setFull(true)
        #expect(screen.begins == false)
        #expect(chat.left == 1)
        chat.setFull(false)
        #expect(screen.begins == true)
        #expect(chat.left == 1)
        over.removeFromSuperview()
        #expect(screen.isTheStacksOwn)
    }
}
}
