import SwiftUI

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

/// O5: where the system draws the status bar inside a tall top safe area at
/// the trailing corner (the opened Duo with its vertical bar disabled), the
/// regular top bar fills that safe area and stops short of the status bar.
public struct InlineStatusBar: Sendable, Equatable {
    /// The top safe area the bar fills.
    public var height: CGFloat
    /// The width the status bar keeps at the bar's trailing end.
    public var trailingInset: CGFloat

    public init(height: CGFloat, trailingInset: CGFloat) {
        self.height = height
        self.trailingInset = trailingInset
    }

    /// The bar row's height: 44 pt buttons with 12 pt above and below.
    public static let barHeight: CGFloat = 68

    /// `occlusions` are the active occlusion regions in window coordinates,
    /// leading-based (mirrored for right to left).
    public static func resolve(windowWidth: CGFloat, safeAreaTop: CGFloat, occlusions: [CGRect]) -> InlineStatusBar? {
        guard safeAreaTop >= barHeight else { return nil }
        let trailingCorner = occlusions.filter { region in
            region.minY <= 0.5 && region.maxX >= windowWidth - 0.5 && region.minX > windowWidth / 2
        }
        guard let minX = trailingCorner.map(\.minX).min() else { return nil }
        return InlineStatusBar(height: safeAreaTop, trailingInset: windowWidth - minX)
    }
}

extension EnvironmentValues {
    /// Set once at the window root by `readsShellLayout()`.
    @Entry public var shellLayout: ShellLayout = .compact
    /// A compact window short enough for the Duo closed adjustments.
    @Entry public var isShortCompact = false
    /// A compact window whose top safe area holds a whole bar row, as on the
    /// closed Duo. The system draws the status bar at the row's trailing
    /// end, which leaves the navigation bar only part of the width.
    @Entry public var sharesBarRowWithStatusBar = false
    /// The closed Duo: a short window with the status bar in the bar row. Each one alone is also
    /// true elsewhere, such as on a small or turned iPhone.
    public var usesTightShell: Bool { isShortCompact && sharesBarRowWithStatusBar }
    /// The panes start beside the status bar, not below it (the opened Duo).
    @Entry public var panesReachTop = false
    /// The window's height, insets included, for content sized by the
    /// room a window has rather than by device (0 before it is measured).
    @Entry public var windowHeight: CGFloat = 0
}

private struct ShellLayoutReader: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var size = CGSize.zero
    @State private var safeAreaTop: CGFloat = 0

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
            .environment(\.shellLayout, layout)
            .environment(\.isShortCompact, layout == .compact && size.height > 0 && size.height < ShellLayout.shortCompactHeight)
            .environment(\.sharesBarRowWithStatusBar, layout == .compact && safeAreaTop >= InlineStatusBar.barHeight)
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

private struct PaneBarHidden: ViewModifier {
    let isHidden: Bool
    @Environment(\.panesReachTop) private var panesReachTop

    func body(content: Content) -> some View {
        content
            .toolbar(isHidden ? .hidden : .automatic, for: .navigationBar)
            .ignoresSafeArea(.container, edges: isHidden && panesReachTop ? .top : [])
    }
}

private struct PlaceListStyle: ViewModifier {
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        if layout == .regular {
            // The rows draw the outline of their card, which a grouped list would clip.
            content.listStyle(.plain)
                .contentMargins(.horizontal, CoderMetrics.space16, for: .scrollContent)
                .contentMargins(.top, 0, for: .scrollContent)
        } else {
            content.listStyle(.insetGrouped)
        }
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
    /// A page that draws its own header in a pane of the regular layout. Its
    /// navigation stack would keep the header below the status bar's row.
    public func paneBarHidden(_ isHidden: Bool) -> some View {
        modifier(PaneBarHidden(isHidden: isHidden))
    }

    /// The list of one of the four places.
    public func placeListStyle() -> some View {
        modifier(PlaceListStyle())
    }

    /// The top margin of a list that leads a regular pane.
    public func paneListMargins() -> some View {
        modifier(PaneListMargins())
    }
}
