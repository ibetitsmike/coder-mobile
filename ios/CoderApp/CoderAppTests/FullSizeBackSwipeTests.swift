import Testing
import UIKit
@testable import CoderApp

extension DemoShellTests {
@MainActor
@Suite("The edge swipe over a panel at full size", .serialized)
struct FullSizeBackSwipeTests {
    @Test func itOnlyLeavesFullSizeAndIsTheStacksAgainAfterwards() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let stack = UINavigationController(rootViewController: UIViewController())
        let chat = UIViewController()
        stack.pushViewController(chat, animated: false)
        window.rootViewController = stack
        window.makeKeyAndVisible()
        stack.view.layoutIfNeeded()
        defer { window.isHidden = true }
        let swipe = try #require(stack.interactivePopGestureRecognizer)
        let own = swipe.delegate

        let holder = FullSizeBackSwipe.Holder()
        var left = 0
        holder.leave = { left += 1 }
        chat.view.addSubview(holder)
        #expect(swipe.delegate === own)

        holder.isFull = true
        holder.update()
        #expect(swipe.delegate?.gestureRecognizerShouldBegin?(swipe) == false)
        #expect(left == 1)
        #expect(stack.interactiveContentPopGestureRecognizer?.isEnabled == false)

        holder.isFull = false
        holder.update()
        #expect(swipe.delegate === own)
        #expect(stack.interactiveContentPopGestureRecognizer?.isEnabled == true)

        holder.isFull = true
        holder.update()
        holder.removeFromSuperview()
        #expect(swipe.delegate === own)
        #expect(stack.viewControllers.count == 2)
    }
}
}
