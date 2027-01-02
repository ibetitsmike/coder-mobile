#if os(iOS)
import SwiftUI
import UIKit

extension View {
    /// Keeps a sheet that is pulled down and reports the attempt, which SwiftUI does not.
    public func interactiveDismissDisabled(_ isDisabled: Bool, onAttempt: @escaping () -> Void) -> some View {
        interactiveDismissDisabled(isDisabled)
            .background { DismissAttemptReader(onAttempt: onAttempt).accessibilityHidden(true) }
    }
}

private struct DismissAttemptReader: UIViewControllerRepresentable {
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.observer.onAttempt = onAttempt
    }

    final class Controller: UIViewController {
        let observer = Observer()

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            var root: UIViewController = self
            while let parent = root.parent { root = parent }
            guard root.presentingViewController != nil, let presentation = root.presentationController,
                  presentation.delegate !== observer else { return }
            observer.original = presentation.delegate as? NSObject
            presentation.delegate = observer
        }
    }

    /// SwiftUI's own delegate still gets every call.
    final class Observer: NSObject, UIAdaptivePresentationControllerDelegate {
        nonisolated(unsafe) weak var original: NSObject?
        var onAttempt: () -> Void = {}

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            (original as? any UIAdaptivePresentationControllerDelegate)?
                .presentationControllerDidAttemptToDismiss?(presentationController)
            onAttempt()
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}
#endif
