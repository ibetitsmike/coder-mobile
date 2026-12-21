import DesignKit
import Foundation

/// The host excludes the sidebar. Resizing the window may clamp the visible
/// width, but must not overwrite the user's preferred width.
public struct InspectorPlacement: Sendable {
    public static let defaultWidth = 340.0
    public let width: CGFloat
    public let isOverlay: Bool

    public init(windowWidth: CGFloat, hostWidth: CGFloat, preferredWidth: CGFloat, expanded: Bool) {
        isOverlay = expanded || windowWidth <= PaneMetrics.threePaneThreshold
            || hostWidth < PaneMetrics.minimumContent + PaneMetrics.minimumInspector
        let available = isOverlay ? hostWidth : hostWidth - PaneMetrics.minimumContent
        width = expanded ? hostWidth : min(available, min(560, max(PaneMetrics.minimumInspector, preferredWidth)))
    }
}
