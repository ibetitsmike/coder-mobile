#if DEBUG && canImport(UIKit)
import UIKit

/// Counts the terminal's layout widths and grid resizes, so the design
/// harness can show whether an animation lays the terminal out per frame.
@MainActor
public enum TerminalLayoutProbe {
    public private(set) static var widths: Set<Int> = []
    public private(set) static var layouts = 0
    public private(set) static var resizes = 0

    public static func reset() {
        widths = []
        layouts = 0
        resizes = 0
    }

    static func noteLayout(width: CGFloat) {
        layouts += 1
        widths.insert(Int(width.rounded()))
    }

    static func noteResize() {
        resizes += 1
    }
}
#endif
