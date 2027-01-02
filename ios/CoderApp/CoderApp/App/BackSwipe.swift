import SwiftUI
import UIKit

/// What the navigation stack's own edge swipe does on a page of the regular layout. The system refuses it
/// there, since the pages hide the navigation bar.
struct BackSwipe: UIViewRepresentable {
    enum Step {
        /// Ends the panel's full size and stays on the page.
        case leavesFullSize(() -> Void)
        case goesBack
    }

    /// Nil leaves the swipe to the system.
    let step: Step?

    func makeUIView(context: Context) -> Page {
        let view = Page()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Page, context: Context) {
        view.step = step
        view.update()
    }

    /// Stands in the page, which it finds the stack by.
    final class Page: UIView {
        var step: Step?
        private weak var swipe: StackSwipe?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        func update() {
            let stack = window != nil && step != nil ? navigationController : nil
            let next = stack.map(StackSwipe.of)
            if swipe !== next { swipe?.remove(self) }
            swipe = next
            next?.add(self)
        }

        private var navigationController: UINavigationController? {
            sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first?.navigationController
        }
    }
}

/// The delegate of one stack's swipe while a page has a say in it. One for the stack and not for each page,
/// since two pages are on screen during a transition.
@MainActor
final class StackSwipe: NSObject, UIGestureRecognizerDelegate {
    private static var key: UInt8 = 0

    private weak var stack: UINavigationController?
    private nonisolated(unsafe) weak var system: (any UIGestureRecognizerDelegate)?
    private var swipedAnywhere = true
    private let pages = NSHashTable<BackSwipe.Page>.weakObjects()

    static func of(_ stack: UINavigationController) -> StackSwipe {
        if let swipe = objc_getAssociatedObject(stack, &key) as? StackSwipe { return swipe }
        let swipe = StackSwipe()
        swipe.stack = stack
        objc_setAssociatedObject(stack, &key, swipe, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return swipe
    }

    func add(_ page: BackSwipe.Page) {
        if pages.allObjects.isEmpty, let stack {
            system = stack.interactivePopGestureRecognizer?.delegate
            swipedAnywhere = stack.interactiveContentPopGestureRecognizer?.isEnabled ?? true
            stack.interactivePopGestureRecognizer?.delegate = self
        }
        pages.add(page)
        holdTheSwipeOverThePage()
    }

    func remove(_ page: BackSwipe.Page) {
        pages.remove(page)
        holdTheSwipeOverThePage()
        if pages.allObjects.isEmpty { stack?.interactivePopGestureRecognizer?.delegate = system }
    }

    private var steps: [BackSwipe.Step] {
        guard let top = stack?.topViewController?.viewIfLoaded else { return [] }
        return pages.allObjects.filter { $0.isDescendant(of: top) }.compactMap(\.step)
    }

    /// The swipe that starts anywhere would take the page away under a panel at full size.
    private func holdTheSwipeOverThePage() {
        let isFull = pages.allObjects.contains { if case .leavesFullSize = $0.step { true } else { false } }
        stack?.interactiveContentPopGestureRecognizer?.isEnabled = !isFull && swipedAnywhere
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        let steps = steps
        for case .leavesFullSize(let leave) in steps {
            leave()
            return false
        }
        guard !steps.isEmpty, let stack else { return system?.gestureRecognizerShouldBegin?(gesture) ?? true }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }

    // Everything else stays the system's, such as which gestures wait for this one.
    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || system?.responds(to: selector) == true
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? { system }
}
