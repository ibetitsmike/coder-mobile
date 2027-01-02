import SwiftUI
import UIKit

/// The app's two layouts (docs/11), chosen by size class and window width,
/// never by device model.
public enum ShellLayout: Sendable, Equatable {
    /// One column with the bottom tab bar: iPhone, Duo closed, narrow windows.
    case compact
    /// Two panes with the tab bar at the top: Duo opened, later iPad.
    case regular

    /// docs/11: regular needs a regular horizontal size class and a window
    /// of at least 700 pt.
    public static let minimumRegularWidth: CGFloat = 700

    /// A compact window shorter than this gets the Duo closed metrics
    /// (docs/11 "Duo closed versus iPhone"): inline titles and one-line rows.
    public static let shortCompactHeight: CGFloat = 760

    public static func resolve(sizeClass: UserInterfaceSizeClass?, width: CGFloat) -> ShellLayout {
        sizeClass == .regular && width >= minimumRegularWidth ? .regular : .compact
    }
}

/// A compact window whose top safe area holds a whole bar row has the status bar in that row.
struct StatusBarRow: Equatable {
    /// The window's width when `end` was read. It comes later than a new width, as when a Duo folds.
    var windowWidth: CGFloat
    var end: CGFloat?

    /// The system tells it some frames after a start or a fold. Until then the last end in a window of
    /// this width counts, so the title does not start in one place and jump to the other.
    static func end(in width: CGFloat, read: StatusBarRow?, defaults: UserDefaults = .standard) -> CGFloat? {
        if let read, read.windowWidth == width { return read.end }
        return (defaults.dictionary(forKey: key)?[name(width)] as? Double).map { CGFloat($0) }
    }

    func remember(in defaults: UserDefaults = .standard) {
        var ends = defaults.dictionary(forKey: Self.key) ?? [:]
        ends[Self.name(windowWidth)] = end.map { Double($0) }
        defaults.set(ends, forKey: Self.key)
    }

    private static let key = "statusBarRowEnds"
    private static func name(_ width: CGFloat) -> String { String(Int(width.rounded())) }

    /// 44 pt buttons with 12 pt above and below.
    static let height: CGFloat = 68

    /// Where the clock and the signs start, which is where the system ends the buttons of the bar.
    /// `occlusions` are in window coordinates, leading-based (mirrored for right to left).
    /// Only a region at the top edge is the status bar. The camera has one of its own below it.
    static func end(windowWidth: CGFloat, occlusions: [CGRect]) -> CGFloat? {
        occlusions.filter { $0.minY < 1 && $0.midX > windowWidth / 2 }.map(\.minX).min()
    }

    /// False in the first frames after a start, a turn or a fold: there is no region yet, or still the
    /// tall one of a vertical status bar over a row that is already there.
    static func isSettled(safeAreaTop: CGFloat, occlusions: [CGRect]) -> Bool {
        !occlusions.isEmpty && (safeAreaTop < height || !occlusions.contains { $0.minY < 1 && $0.maxY > safeAreaTop * 1.25 })
    }
}

/// Reads `StatusBarRow.end` from the window, as SwiftUI's geometry proxy only reports regions that
/// overlap the measured view.
private struct StatusBarRowReader: UIViewRepresentable {
    @Binding var row: StatusBarRow?

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = {
            guard row != $0 else { return }
            row = $0
            if $0.end != nil { $0.remember() }
        }
    }

    final class ReaderView: UIView {
        var onChange: ((StatusBarRow) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        /// UIKit calls it again when the regions change.
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window, #available(iOS 27.1, *) else { return }
            let width = window.bounds.width
            let isMirrored = window.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let regions = window.reservedRegions(kind: .occlusion)
            guard StatusBarRow.isSettled(safeAreaTop: window.safeAreaInsets.top, occlusions: regions.map(\.frame)) else { return }
            let end = StatusBarRow.end(windowWidth: width, occlusions: regions.map { region in
                var frame = region.frame
                if isMirrored { frame.origin.x = width - frame.maxX }
                return frame
            })
            DispatchQueue.main.async { [onChange] in onChange?(StatusBarRow(windowWidth: width, end: end)) }
        }
    }
}

/// O5: the column of the opened Duo's vertical status bar, which the system
/// keeps free at one side of the window.
public struct StatusColumn: Sendable, Equatable {
    public var leading: CGFloat = 0
    public var trailing: CGFloat = 0
    /// How far the clock and the signs reach down.
    public var height: CGFloat = 0

    public init(leading: CGFloat = 0, trailing: CGFloat = 0, height: CGFloat = 0) {
        self.leading = leading
        self.trailing = trailing
        self.height = height
    }

    /// The safe areas that the rail and the column fill.
    public func edges(isRailOpen: Bool) -> Edge.Set {
        var edges: Edge.Set = []
        if trailing > 0 { edges.insert(.trailing) }
        if leading > 0, isRailOpen { edges.insert(.leading) }
        return edges
    }

    /// `occlusions` are the active occlusion regions in window coordinates,
    /// leading-based (mirrored for right to left).
    public static func resolve(windowWidth: CGFloat, leading: CGFloat, trailing: CGFloat, occlusions: [CGRect]) -> StatusColumn {
        let sides = [
            (StatusColumn(trailing: trailing), CGRect(x: windowWidth - trailing, y: 0, width: trailing, height: 1)),
            (StatusColumn(leading: leading), CGRect(x: 0, y: 0, width: leading, height: 1)),
        ]
        for (column, top) in sides where top.width > 0 {
            guard let height = occlusions.filter({ $0.intersects(top) && $0.width <= top.width + 1 }).map(\.maxY).max() else { continue }
            var column = column
            column.height = height
            return column
        }
        return StatusColumn()
    }
}

extension EnvironmentValues {
    /// Set once at the window root by `readsShellLayout()`.
    @Entry public var shellLayout: ShellLayout = .compact
    /// A compact window short enough for the Duo closed adjustments.
    @Entry public var isShortCompact = false
    /// A compact window whose top safe area holds a whole bar row, as on the
    /// closed Duo and on the open one held upright. The system draws the status bar at the row's trailing
    /// end, which leaves the navigation bar only part of the width.
    @Entry public var sharesBarRowWithStatusBar = false
    /// Where the status bar starts in such a row. Nil where the system does not say it.
    @Entry var statusBarRowEnd: CGFloat?
    /// The closed Duo: a short window with the status bar in the bar row. Each one alone is also
    /// true elsewhere, such as on a small or turned iPhone.
    public var usesTightShell: Bool { isShortCompact && sharesBarRowWithStatusBar }
    /// The window's height, insets included, for content sized by the
    /// room a window has rather than by device (0 before it is measured).
    @Entry public var windowHeight: CGFloat = 0
}

private struct ShellLayoutReader: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var size = CGSize.zero
    @State private var safeAreaTop: CGFloat = 0
    @State private var statusBarRow: StatusBarRow?

    func body(content: Content) -> some View {
        let layout = ShellLayout.resolve(sizeClass: sizeClass, width: size.width)
        content
            // The whole window: the keyboard and bars only move the split
            // between size and insets.
            .onGeometryChange(for: CGSize.self) { proxy in
                let insets = proxy.safeAreaInsets
                return CGSize(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    height: proxy.size.height + insets.top + insets.bottom
                )
            } action: { size = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeAreaTop = $0 }
            .background { StatusBarRowReader(row: $statusBarRow).ignoresSafeArea().accessibilityHidden(true) }
            .environment(\.statusBarRowEnd, StatusBarRow.end(in: size.width, read: statusBarRow))
            .environment(\.shellLayout, layout)
            .environment(\.isShortCompact, layout == .compact && size.height > 0 && size.height < ShellLayout.shortCompactHeight)
            .environment(\.sharesBarRowWithStatusBar, layout == .compact && safeAreaTop >= StatusBarRow.height)
            .environment(\.windowHeight, size.height)
            .environment(\.windowWidth, size.width)
    }
}

extension View {
    /// Measures the window and publishes `shellLayout` and `isShortCompact`
    /// to everything below, sheets included.
    public func readsShellLayout() -> some View {
        modifier(ShellLayoutReader())
    }
}

private struct PaneListMargins: ViewModifier {
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        if layout == .regular {
            // A list starts at the top edge of its pane, not
            // below the space a hidden large title would take.
            content.contentMargins(.top, CoderMetrics.space8, for: .scrollContent)
        } else {
            content
        }
    }
}

extension View {
    /// The top margin of a list that leads a regular pane.
    public func paneListMargins() -> some View {
        modifier(PaneListMargins())
    }
}
