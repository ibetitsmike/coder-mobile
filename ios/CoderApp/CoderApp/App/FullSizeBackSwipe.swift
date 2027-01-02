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
        var leave: () -> Void = {}
        private weak var swipe: StackSwipe?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        func update() {
            let next = window != nil && isFull ? navigationController.map(StackSwipe.of) : nil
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

/// Holds one stack's swipe while a page needs it. One for the stack and not for each page: a page that
/// opens is on screen before the one below it leaves, and only the last one may give the swipe back.
@MainActor
final class StackSwipe: NSObject, UIGestureRecognizerDelegate {
    private static var key: UInt8 = 0

    private weak var stack: UINavigationController?
    private weak var ownDelegate: (any UIGestureRecognizerDelegate)?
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
            stack.interactiveContentPopGestureRecognizer?.isEnabled = false
        }
        holders[ObjectIdentifier(holder)] = { [weak holder] in holder }
    }

    func remove(_ holder: FullSizeBackSwipe.Holder) {
        holders[ObjectIdentifier(holder)] = nil
        guard holders.isEmpty, let stack else { return }
        stack.interactivePopGestureRecognizer?.delegate = ownDelegate
        stack.interactiveContentPopGestureRecognizer?.isEnabled = swipedAnywhere
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let page = stack?.topViewController?.viewIfLoaded,
              let holder = holders.values.lazy.compactMap({ $0() }).first(where: { $0.isDescendant(of: page) })
        else { return ownDelegate?.gestureRecognizerShouldBegin?(gesture) ?? false }
        holder.leave()
        return false
    }
}
