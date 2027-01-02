import SwiftUI

/// A row's place in its card.
public enum CardPosition: Sendable, Equatable {
    case only, first, middle, last

    public init(index: Int, count: Int) {
        switch (index == 0, index == count - 1) {
        case (true, true): self = .only
        case (true, false): self = .first
        case (false, true): self = .last
        case (false, false): self = .middle
        }
    }

    public static func positions<ID: Hashable>(of ids: [ID]) -> [ID: CardPosition] {
        Dictionary(ids.enumerated().map { ($1, CardPosition(index: $0, count: ids.count)) }, uniquingKeysWith: { first, _ in first })
    }

    var isTop: Bool { self == .first || self == .only }
    var isBottom: Bool { self == .last || self == .only }
}

/// The part of an outlined card behind one of its rows.
public struct CardRowBackground: View {
    let position: CardPosition
    let isSelected: Bool
    let surface: Color
    let cornerRadius: CGFloat

    /// `surface` is what the card lies on.
    public init(
        _ position: CardPosition, isSelected: Bool = false, on surface: Color = CoderColor.surfacePrimary, cornerRadius: CGFloat = 14
    ) {
        self.position = position
        self.surface = surface
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let edge = CardEdge(position: position, radius: cornerRadius)
        CardEdge(position: position, radius: cornerRadius, isArea: true).fill(isSelected ? CoderColor.surfaceSecondary : surface)
            .overlay { edge.stroke(CoderColor.border, lineWidth: 1) }
            .overlay(alignment: .bottom) {
                if !position.isBottom { CoderColor.border.frame(height: 1) }
            }
    }
}

/// Open where the card goes on in the next row, closed as an area.
struct CardEdge: Shape {
    let position: CardPosition
    var radius: CGFloat = 14
    var isArea = false

    func path(in rect: CGRect) -> Path {
        let box = CGRect(
            x: rect.minX + 0.5, y: rect.minY + (position.isTop ? 0.5 : 0),
            width: rect.width - 1, height: rect.height - (position.isTop ? 0.5 : 0) - (position.isBottom ? 0.5 : 0)
        )
        // Its two sides alone have nothing between them to fill.
        if isArea, position == .middle { return Path(box) }
        let top = position.isTop ? radius : 0
        let bottom = position.isBottom ? radius : 0
        var path = Path()
        if position == .only { return Path(roundedRect: box, cornerRadius: radius) }
        if position.isBottom {
            path.move(to: CGPoint(x: box.maxX, y: box.minY))
            path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: bottom)
            path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.minY), radius: bottom)
            path.addLine(to: CGPoint(x: box.minX, y: box.minY))
        } else {
            path.move(to: CGPoint(x: box.minX, y: box.maxY))
            if top > 0 {
                path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: top)
                path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: top)
            } else {
                path.addLine(to: CGPoint(x: box.minX, y: box.minY))
                path.move(to: CGPoint(x: box.maxX, y: box.minY))
            }
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        }
        return path
    }
}
