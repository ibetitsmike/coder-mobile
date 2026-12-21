import SwiftUI

extension View {
    /// An SF Symbol of `size` points, in a `side` point square when given,
    /// that grows with Dynamic Type: the glyph to twice its size, the square
    /// to one and a half times. A fixed 11 pt × beside accessibility-size
    /// text was too small to find; the caps keep a row of them in bounds.
    public func scaledGlyph(size: CGFloat, weight: Font.Weight = .regular, side: CGFloat? = nil) -> some View {
        modifier(ScaledGlyph(size: size, weight: weight, side: side))
    }
}

private struct ScaledGlyph: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let side: CGFloat?
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let frame = side.map { $0 * min(scale, 1.5) }
        content
            .font(.system(size: size * min(scale, 2), weight: weight))
            .frame(width: frame, height: frame)
    }
}
