import SwiftUI

extension EnvironmentValues {
    /// Set by `cardListRow()`: the card is a List row of its own.
    @Entry var fillsListRow = false
}

extension View {
    /// Lays a card out as a List row of its own: no insets, no row
    /// background, and `cardChrome` drawn in the row's shape.
    public func cardListRow() -> some View {
        environment(\.fillsListRow, true)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }

    /// A card's fill and optional border, in `CoderMetrics.cardRadius`
    /// corners.
    ///
    /// Inside `cardListRow()` the corners follow the row instead. A List row
    /// clips its content to its own rounded shape, which on larger iPhones
    /// has a bigger radius than the card and is close to a capsule on a short
    /// row; card corners smaller than the row's lose their border to that
    /// clip. The card is also clipped to its shape, so scrolled content
    /// never shows past its corners.
    public func cardChrome(fill: Color = CoderColor.surfaceSecondary, border: Color? = nil) -> some View {
        modifier(CardChrome(fill: fill, border: border))
    }
}

struct CardChrome: ViewModifier {
    let fill: Color
    let border: Color?
    @Environment(\.fillsListRow) private var fillsListRow

    func body(content: Content) -> some View {
        if fillsListRow {
            let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(CoderMetrics.cardRadius)))
            content
                .background(shape.fill(fill))
                // The shape cannot be inset: a stroke twice as wide, clipped
                // to the shape, leaves the inner half that strokeBorder draws.
                .overlay { if let border { shape.stroke(border, lineWidth: 2) } }
                .clipShape(shape)
        } else {
            let shape = RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous)
            content
                .background(shape.fill(fill))
                .overlay { if let border { shape.strokeBorder(border) } }
        }
    }
}
