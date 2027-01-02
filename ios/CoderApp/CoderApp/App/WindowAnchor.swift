import SwiftUI

/// The window of a shell. An iPad can show several.
@MainActor
final class WindowAnchor {
    fileprivate weak var view: UIView?
    var window: UIWindow? { view?.window }
}

struct WindowAnchorView: UIViewRepresentable {
    let anchor: WindowAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The list of the selected tab goes back to its top, as a second tap on a system tab does.
@MainActor
func scrollVisibleListToTop(in window: UIWindow?, animated: Bool) {
    func list(in view: UIView) -> UICollectionView? {
        guard !view.isHidden else { return nil }
        if let list = view as? UICollectionView { return list }
        return view.subviews.lazy.compactMap(list(in:)).first
    }
    guard let window, let list = list(in: window) else { return }
    list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: animated)
}
