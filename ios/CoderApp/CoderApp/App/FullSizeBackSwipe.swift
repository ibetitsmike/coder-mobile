import SwiftUI
import UIKit

/// While the panel is at full size, the navigation stack's own edge swipe only leaves full size. It
/// then works for the first page of a stack too. The swipe over the whole page waits meanwhile.
struct FullSizeBackSwipe: UIViewRepresentable {
    let isFull: Bool
    let leave: () -> Void

    func makeUIView(context: Context) -> Holder {
        let view = Holder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Holder, context: Context) {
        view.leave = leave
        view.isFull = isFull
        view.update()
    }

    /// Stands in the page, which it finds the stack by.
    final class Holder: UIView {
        var isFull = false
        var goesBack = false
        var leave: () -> Void = {}
        private weak var swipe: StackSwipe?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        func update() {
            let next = window != nil && (isFull || goesBack) ? navigationController.map(StackSwipe.of) : nil
            guard next !== swipe else { return }
            swipe?.remove(self)
            swipe = next
            next?.add(self)
        }

        private var navigationController: UINavigationController? {
            sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first?.navigationController
        }
    }
}

/// Lets the stack's swipe go back from a page that hides the navigation bar, where the system refuses it.
struct PageBackSwipe: UIViewRepresentable {
    func makeUIView(context: Context) -> FullSizeBackSwipe.Holder {
        let view = FullSizeBackSwipe.Holder()
        view.isUserInteractionEnabled = false
        view.goesBack = true
        return view
    }

    func updateUIView(_ view: FullSizeBackSwipe.Holder, context: Context) {}
}

/// Holds one stack's swipe while a page needs it. One for the stack and not for each page: a page that
/// opens is on screen before the one below it leaves, and only the last one may give the swipe back.
@MainActor
final class StackSwipe: NSObject, UIGestureRecognizerDelegate {
    private static var key: UInt8 = 0

    private weak var stack: UINavigationController?
    private nonisolated(unsafe) weak var ownDelegate: (any UIGestureRecognizerDelegate)?
    private var swipedAnywhere = true
    private var holders: [ObjectIdentifier: () -> FullSizeBackSwipe.Holder?] = [:]

    static func of(_ stack: UINavigationController) -> StackSwipe {
        if let swipe = objc_getAssociatedObject(stack, &key) as? StackSwipe { return swipe }
        let swipe = StackSwipe()
        swipe.stack = stack
        objc_setAssociatedObject(stack, &key, swipe, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return swipe
    }

    func add(_ holder: FullSizeBackSwipe.Holder) {
        if holders.isEmpty, let stack {
            ownDelegate = stack.interactivePopGestureRecognizer?.delegate
            swipedAnywhere = stack.interactiveContentPopGestureRecognizer?.isEnabled ?? true
            stack.interactivePopGestureRecognizer?.delegate = self
        }
        holders[ObjectIdentifier(holder)] = { [weak holder] in holder }
        updateContentSwipe()
    }

    func remove(_ holder: FullSizeBackSwipe.Holder) {
        holders[ObjectIdentifier(holder)] = nil
        updateContentSwipe()
        if holders.isEmpty { stack?.interactivePopGestureRecognizer?.delegate = ownDelegate }
    }

    private func updateContentSwipe() {
        let isFull = holders.values.contains { $0()?.isFull == true }
        stack?.interactiveContentPopGestureRecognizer?.isEnabled = swipedAnywhere && !isFull
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        let page = stack?.topViewController?.viewIfLoaded
        let onTop = holders.values.compactMap { $0() }.filter { page.map($0.isDescendant) == true }
        if let full = onTop.first(where: \.isFull) {
            full.leave()
            return false
        }
        guard !onTop.isEmpty, let stack else { return ownDelegate?.gestureRecognizerShouldBegin?(gesture) ?? false }
        // On the first page or during a transition the swipe would hang the stack.
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }

    // Everything else stays the system's, such as which gestures wait for this one.
    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || ownDelegate?.responds(to: selector) == true
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? { ownDelegate }
}
