import SwiftUI

/// Widths of the regular layout's rail and column. Small windows leave them less.
public enum SideColumns {
    /// The rail, the list and the detail move as one.
    public static let animation = Animation.smooth(duration: 0.3)

    public static func rail(in window: CGFloat) -> CGFloat { window < 900 ? 72 : 88 }

    public static func column(in window: CGFloat) -> CGFloat { window < 900 ? 64 : 72 }
}

public enum PaneMetrics {
    /// Of the list, the chat and the panel where they stand side by side.
    public static let minimumPane: CGFloat = 360
    /// The chat's column, which stands in the middle of a wider pane.
    public static let chatColumn: CGFloat = 720 + 2 * CoderMetrics.space16

    /// The open panel takes the place of the list and the rail in a window without room for all of
    /// them. It counts the rail also while it is closed, so that opening it never hides the list.
    public static func panelReplacesList(in window: CGFloat) -> Bool {
        window - SideColumns.rail(in: window) - SideColumns.column(in: window) < 3 * minimumPane
    }
}

public enum RegularSidebar {
    public static let defaultWidth: CGFloat = 360
    public static let minimumWidth: CGFloat = 280

    public static func width(_ preferred: CGFloat, in window: CGFloat, besides columns: CGFloat = 0, inspector: Bool) -> CGFloat {
        let inline = inspector && !PaneMetrics.panelReplacesList(in: window)
        let reserved = PaneMetrics.minimumPane * (inline ? 2 : 1)
        return max(minimumWidth, min(preferred, 480, window - columns - reserved))
    }

    /// Where the detail's column begins in a window with a rail and a list of `leading` points.
    public static func detailEdge(_ leading: CGFloat, in window: CGFloat, trailing: CGFloat) -> CGFloat {
        leading + max(0, window - leading - trailing - PaneMetrics.chatColumn) / 2
    }
}

/// Set in a window where the open panel takes the place of the list and the rail.
public struct PanelReplacement: Equatable, Sendable {
    /// What the rail and the list take from the window while the panel is closed.
    public var leadingWidth: CGFloat
    /// What the chat and the panel share.
    public var hostWidth: CGFloat
    /// The unread count of the list, which the panel hides.
    public var badge: String?

    public init(leadingWidth: CGFloat, hostWidth: CGFloat, badge: String? = nil) {
        self.leadingWidth = leadingWidth
        self.hostWidth = hostWidth
        self.badge = badge
    }
}
