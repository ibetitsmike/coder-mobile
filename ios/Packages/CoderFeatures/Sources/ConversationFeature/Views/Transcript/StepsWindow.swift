import SwiftUI

/// Where the parts of the open list sit while the card is closed, in the list's own coordinates.
struct StepsWindowPlan: Equatable {
    struct PreviewRow: Equatable {
        var minY: CGFloat
        var height: CGFloat
    }

    /// A part of the open list that moves as one piece, down to the next one.
    struct Segment: Equatable {
        var minY: CGFloat
        /// Added to its open place while the card is closed.
        var closedShift: CGFloat
    }

    var segments: [Segment] = []

    /// `rows` are the rows that the closed card shows too, in list order.
    init(rows: [PreviewRow]) {
        var closedY: CGFloat = 0
        var previousEnd: CGFloat?
        for row in rows {
            if previousEnd.map({ abs($0 - row.minY) < 0.5 }) != true {
                segments.append(Segment(minY: segments.isEmpty ? 0 : row.minY, closedShift: closedY - row.minY))
            }
            closedY += row.height
            previousEnd = row.minY + row.height
        }
    }

    func closedShift(at y: CGFloat) -> CGFloat {
        segments.last { $0.minY <= y + 0.5 }?.closedShift ?? 0
    }
}

struct IsPreviewRow: LayoutValueKey {
    static let defaultValue = false
}

/// The open list. Its size never depends on `progress`, so the cell gets its final height at once.
struct StepsListLayout: Layout, Animatable {
    /// 0 is the closed card, 1 the open one.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func makeCache(subviews: Subviews) -> [CGFloat: [CGFloat]] { [:] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: [CGFloat]]) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: heights(subviews, width: width, cache: &cache).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: [CGFloat]]) {
        let heights = heights(subviews, width: bounds.width, cache: &cache)
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            tops.append(y)
            y += height
        }
        let plan = StepsWindowPlan(rows: subviews.indices.filter { subviews[$0][IsPreviewRow.self] }.map {
            .init(minY: tops[$0], height: heights[$0])
        })
        for index in subviews.indices {
            subviews[index].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + tops[index] + plan.closedShift(at: tops[index]) * (1 - progress)),
                proposal: ProposedViewSize(width: bounds.width, height: heights[index])
            )
        }
    }

    private func heights(_ subviews: Subviews, width: CGFloat, cache: inout [CGFloat: [CGFloat]]) -> [CGFloat] {
        if let known = cache[width], known.count == subviews.count { return known }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        cache[width] = heights
        return heights
    }
}

/// One clock for the list inside the card and for the layers around it.
enum StepsMotion {
    static let opening = 0.46
    static let curve: (Double, Double, Double, Double) = (0.32, 0.72, 0, 1)
}
