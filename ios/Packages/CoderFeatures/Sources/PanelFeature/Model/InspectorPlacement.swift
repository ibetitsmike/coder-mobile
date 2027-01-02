import DesignKit
import Foundation

/// How the chat and the open panel share their width. Resizing the window may clamp the
/// visible width, but must not overwrite the user's preferred width.
public struct InspectorPlacement: Sendable, Equatable {
    public static let defaultWidth = 480.0
    public let width: CGFloat
    /// The chat keeps it under an expanded panel, so that its transcript is not laid out again.
    public let chatWidth: CGFloat
    public let isResizable: Bool

    public init(hostWidth: CGFloat, preferredWidth: CGFloat, expanded: Bool) {
        let half = hostWidth / 2
        let narrowest = min(PaneMetrics.minimumPane, half)
        let widest = max(half, hostWidth - PaneMetrics.minimumPane)
        let docked = min(widest, max(narrowest, preferredWidth))
        width = expanded ? hostWidth : docked
        chatWidth = hostWidth - docked
        isResizable = !expanded && widest > narrowest
    }
}
