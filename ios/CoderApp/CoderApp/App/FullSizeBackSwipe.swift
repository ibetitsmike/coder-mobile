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

    final class Holder: UIView, UIGestureRecognizerDelegate {
        var isFull = false
        var leave: () -> Void = {}
        private weak var held: UINavigationController?
        private weak var ownDelegate: (any UIGestureRecognizerDelegate)?
        private var swipedAnywhere = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        func update() {
            let stack = window != nil && isFull ? navigationController : nil
            guard stack !== held else { return }
            if let held {
                held.interactivePopGestureRecognizer?.delegate = ownDelegate
                held.interactiveContentPopGestureRecognizer?.isEnabled = swipedAnywhere
            }
            held = stack
            if let stack {
                ownDelegate = stack.interactivePopGestureRecognizer?.delegate
                swipedAnywhere = stack.interactiveContentPopGestureRecognizer?.isEnabled ?? true
                stack.interactivePopGestureRecognizer?.delegate = self
                stack.interactiveContentPopGestureRecognizer?.isEnabled = false
            }
        }

        private var navigationController: UINavigationController? {
            sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first?.navigationController
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard gesture === held?.interactivePopGestureRecognizer else { return super.gestureRecognizerShouldBegin(gesture) }
            leave()
            return false
        }
    }
}
