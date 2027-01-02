import os
import SwiftUI

/// Where the row that the closed card shows lies in the open list. The list's layout writes it, so the
/// motion knows it as soon as the cell has its new size. SwiftUI also lays out on other threads.
final class StepsWindow: Sendable {
    private let shift = OSAllocatedUnfairLock<CGFloat?>(initialState: nil)

    /// From its place in the open list to its place in the closed card. Nil while the list is not laid out.
    var closedShift: CGFloat? {
        get { shift.withLock { $0 } }
        set { shift.withLock { $0 = newValue } }
    }
}

extension EnvironmentValues {
    @Entry var stepsWindow: StepsWindow?
}

struct IsPreviewRow: LayoutValueKey {
    static let defaultValue = false
}

/// The open list, a plain column that tells where its first preview row is.
struct StepsListLayout: Layout {
    let window: StepsWindow?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: heights(subviews, width: width).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y: CGFloat = 0
        var shift: CGFloat?
        for (subview, height) in zip(subviews, heights(subviews, width: bounds.width)) {
            if shift == nil, subview[IsPreviewRow.self] { shift = -y }
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
        window?.closedShift = shift
    }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }
}
