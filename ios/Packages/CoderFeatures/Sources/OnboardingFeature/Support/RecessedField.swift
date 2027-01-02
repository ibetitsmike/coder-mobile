import DesignKit
import SwiftUI

extension View {
    /// The box of an onboarding field, which lies deeper than the page around it.
    func recessedField(border: Color, isEmphasized: Bool) -> some View {
        modifier(RecessedField(border: border, isEmphasized: isEmphasized))
    }
}

private struct RecessedField: ViewModifier {
    let border: Color
    /// In focus or with an error.
    let isEmphasized: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let shade = colorScheme == .dark ? Color.black.opacity(0.5) : CoderColor.contentPrimary.opacity(0.1)
        content
            // The radius is half the blur of the design (4).
            .background(shape.fill(CoderColor.surfaceRecessed.shadow(.inner(color: shade, radius: 2, y: 2))))
            .overlay(shape.strokeBorder(border, lineWidth: isEmphasized ? 1.5 : 1))
    }
}
