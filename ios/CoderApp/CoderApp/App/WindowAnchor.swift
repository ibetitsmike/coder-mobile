import SwiftUI

/// The window of a shell. An iPad can show several.
@MainActor
final class WindowAnchor {
    fileprivate weak var view: UIView?
    var window: UIWindow? { view?.window }

    /// The navigation stack around the anchor: one pane of the wide layout.
    var pane: UIView? {
        sequence(first: view as UIResponder?) { $0?.next }.lazy.compactMap { $0 as? UINavigationController }.first?.view
    }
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

extension UIWindow {
    /// An open search field on the phone is presented too, but the bar stays in reach.
    var hasSheet: Bool {
        sequence(first: rootViewController) { $0?.presentedViewController }
            .dropFirst().contains { $0 != nil && !($0 is UISearchController) }
    }
}

/// The list of the selected tab goes back to its top, as a second tap on a system tab does.
/// In wide windows `root` is the pane of the list, since an open chat is a collection view too.
@MainActor
func scrollVisibleListToTop(in root: UIView?, animated: Bool) {
    func list(in view: UIView) -> UICollectionView? {
        guard !view.isHidden else { return nil }
        if let list = view as? UICollectionView { return list }
        return view.subviews.lazy.compactMap(list(in:)).first
    }
    guard let root, let list = list(in: root) else { return }
    list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: animated)
}
