import SwiftUI

/// A line's time and output, the output wrapping beside the time. Both
/// texts share one font, so their tops line up their first baselines as
/// `HStack(alignment: .firstTextBaseline)` would, without its probing.
/// When the room beside the time is narrower than the time itself (large
/// accessibility sizes), the output goes under the time at full width.
public struct LogLineLayout: Layout {
    private static let stackedSpacing: CGFloat = 2
    private let spacing: CGFloat

    public init(spacing: CGFloat = CoderMetrics.space8) {
        self.spacing = spacing
    }

    public struct Cache {
        var width: CGFloat??
        var sizes: (time: CGSize, output: CGSize, stacked: Bool)?
    }

    public func makeCache(subviews: Subviews) -> Cache { Cache() }

    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let (time, output, stacked) = sizes(width: proposal.width, subviews: subviews, cache: &cache)
        if stacked {
            return CGSize(width: proposal.width ?? max(time.width, output.width), height: time.height + Self.stackedSpacing + output.height)
        }
        return CGSize(width: proposal.width ?? time.width + spacing + output.width, height: max(time.height, output.height))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let (time, output, stacked) = sizes(width: bounds.width, subviews: subviews, cache: &cache)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(time))
        let origin = stacked
            ? CGPoint(x: bounds.minX, y: bounds.minY + time.height + Self.stackedSpacing)
            : CGPoint(x: bounds.minX + time.width + spacing, y: bounds.minY)
        subviews[1].place(at: origin, proposal: ProposedViewSize(output))
    }

    private func sizes(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> (CGSize, CGSize, Bool) {
        if let sizes = cache.sizes, cache.width == .some(width) { return sizes }
        let time = subviews[0].sizeThatFits(.unspecified)
        let besideWidth = width.map { max($0 - time.width - spacing, 0) }
        let stacked = besideWidth.map { $0 < time.width } ?? false
        let outputWidth = stacked ? width : besideWidth
        let fit = subviews[1].sizeThatFits(ProposedViewSize(width: outputWidth, height: nil))
        let sizes = (time, CGSize(width: outputWidth ?? fit.width, height: fit.height), stacked)
        cache = Cache(width: .some(width), sizes: sizes)
        return sizes
    }
}
