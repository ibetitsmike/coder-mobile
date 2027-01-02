import CoreGraphics

public enum PaneMetrics {
    public static let threePaneThreshold: CGFloat = 1100
    public static let minimumContent: CGFloat = 360
    public static let minimumInspector: CGFloat = 300
}

public enum RegularSidebar {
    public static let defaultWidth: CGFloat = 360
    public static let minimumWidth: CGFloat = 280

    public static func width(_ preferred: CGFloat, in window: CGFloat, besides columns: CGFloat = 0, inspector: Bool) -> CGFloat {
        let inline = inspector && window > PaneMetrics.threePaneThreshold
        let reserved = PaneMetrics.minimumContent + (inline ? PaneMetrics.minimumInspector : 0)
        return max(minimumWidth, min(preferred, 480, window - columns - reserved))
    }
}
