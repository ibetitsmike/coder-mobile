#if DEBUG
import UIKit

/// Opens a list row's context menu without a touch, so `-CoderScreen
/// Agents-ChatActions` can show screen 08. UIKit has no public call for this;
/// the private `_presentMenuAtLocation:` is acceptable in a Debug-only harness.
/// Rows are found by index path because SwiftUI builds the accessibility
/// tree only while an assistive technology runs.
@MainActor
enum ContextMenuPresenter {
    static func present(at indexPath: IndexPath) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        let selector = NSSelectorFromString("_presentMenuAtLocation:")
        for collection in windows.flatMap(collectionViews(in:)) {
            guard let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  let interaction = collection.interactions.compactMap({ $0 as? UIContextMenuInteraction }).first,
                  interaction.responds(to: selector) else { continue }
            typealias Present = @convention(c) (AnyObject, Selector, CGPoint) -> Void
            let present = unsafeBitCast(interaction.method(for: selector), to: Present.self)
            present(interaction, selector, CGPoint(x: frame.midX, y: frame.midY))
            return
        }
        // A stale index path would otherwise leave the shot without its menu and say nothing.
        print("ContextMenuPresenter: no row with a context menu at \(indexPath)")
    }

    private static func collectionViews(in view: UIView) -> [UICollectionView] {
        (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(collectionViews(in:))
    }
}
#endif
