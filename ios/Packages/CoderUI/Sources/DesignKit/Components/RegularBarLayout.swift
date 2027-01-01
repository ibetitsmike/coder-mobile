import SwiftUI

/// The regular top bar's row (screens 29 to 32): leading controls, a centre
/// view and trailing controls. The centre view sits at the row's middle,
/// which is the window's, and moves aside only as far as a side needs.
public struct RegularBarLayout: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat = 12) {
        self.spacing = spacing
    }

    /// The centre view's leading x, relative to the row's leading edge.
    public static func centerOrigin(width: CGFloat, leading: CGFloat, center: CGFloat, trailing: CGFloat, spacing: CGFloat) -> CGFloat {
        let lowest = leading > 0 ? leading + spacing : 0
        let highest = width - center - (trailing > 0 ? trailing + spacing : 0)
        let centred = (width - center) / 2
        guard lowest <= highest else { return lowest }
        return min(max(centred, lowest), highest)
    }

    /// The leading view's ideal width and the narrowest it can get (a
    /// truncating search query; fixed controls do not shrink).
    public struct Leading: Equatable, Sendable {
        public var ideal: CGFloat
        public var minimum: CGFloat

        public init(ideal: CGFloat, minimum: CGFloat) {
            self.ideal = ideal
            self.minimum = min(minimum, ideal)
        }

        public static func fixed(_ width: CGFloat) -> Leading {
            Leading(ideal: width, minimum: width)
        }
    }

    /// Where the three views go: leading x and width within the row.
    public struct Placement: Equatable, Sendable {
        public var leadingWidth: CGFloat
        public var centerX: CGFloat
        public var centerWidth: CGFloat
        public var trailingX: CGFloat
    }

    /// `centerForms` are the centre view's widths, widest first (the tabs
    /// with titles, icons only, one menu). The row gives up the leading
    /// view's tail first, then the wider centre forms, and never shrinks a
    /// fixed control, so nothing overlaps while the narrowest form fits.
    public static func placement(
        width: CGFloat, leading: Leading, centerForms: [CGFloat], trailing: CGFloat, spacing: CGFloat
    ) -> Placement {
        let trailingGap = trailing > 0 ? trailing + spacing : 0
        func leadingRoom(_ center: CGFloat) -> CGFloat {
            width - trailingGap - center - (leading.ideal > 0 ? spacing : 0)
        }
        let centerWidth = centerForms.first { leading.minimum <= leadingRoom($0) + 0.5 } ?? centerForms.last ?? 0
        let leadingWidth = min(leading.ideal, max(leading.minimum, leadingRoom(centerWidth)))
        let centerX = centerOrigin(
            width: width, leading: leadingWidth, center: centerWidth, trailing: trailing, spacing: spacing
        )
        return Placement(
            leadingWidth: leadingWidth, centerX: centerX, centerWidth: centerWidth, trailingX: width - trailing
        )
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: proposal.width ?? natural, height: sizes.map(\.height).max() ?? 0)
    }

    /// The centre view is a `ViewThatFits`: proposed less than one form's
    /// width, it reports the next narrower form, down to its last.
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let leading = Leading(
            ideal: subviews[0].sizeThatFits(.unspecified).width,
            minimum: subviews[0].sizeThatFits(ProposedViewSize(width: 0, height: nil)).width
        )
        var centerForms = [subviews[1].sizeThatFits(.unspecified).width]
        while let last = centerForms.last, last > 1 {
            let next = subviews[1].sizeThatFits(ProposedViewSize(width: last - 1, height: nil)).width
            guard next < last else { break }
            centerForms.append(next)
        }
        let trailing = subviews[2].sizeThatFits(.unspecified).width
        let placement = Self.placement(
            width: bounds.width, leading: leading, centerForms: centerForms, trailing: trailing, spacing: spacing
        )
        let frames = [
            (placement.leadingWidth, bounds.minX),
            (placement.centerWidth, bounds.minX + placement.centerX),
            (trailing, bounds.minX + placement.trailingX),
        ]
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: frame.1, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: frame.0, height: nil)
            )
        }
    }
}

public enum PaneMetrics {
    public static let threePaneThreshold: CGFloat = 1100
    public static let minimumContent: CGFloat = 360
    public static let minimumInspector: CGFloat = 300
}

public enum RegularSidebar {
    public static let defaultWidth: CGFloat = 360
    public static let minimumWidth: CGFloat = 264

    public static func width(_ preferred: CGFloat, in window: CGFloat, besides columns: CGFloat = 0, inspector: Bool) -> CGFloat {
        let inline = inspector && window > PaneMetrics.threePaneThreshold
        let reserved = PaneMetrics.minimumContent + (inline ? PaneMetrics.minimumInspector : 0)
        return max(minimumWidth, min(preferred, 480, window - columns - reserved))
    }
}
