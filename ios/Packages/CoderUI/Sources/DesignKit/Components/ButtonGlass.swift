import SwiftUI

extension View {
    /// The system's glass behind a button of the regular layout, or behind a pill with several. A prominent
    /// one has the light fill of a primary action.
    public func buttonGlass(isProminent: Bool = false, in shape: some Shape = Circle()) -> some View {
        glassEffect((isProminent ? Glass.regular.tint(CoderColor.surfaceInvertPrimary) : .regular).interactive(), in: shape)
    }

    /// Draws the glass of neighbouring buttons together. They never flow into each other.
    public func glassNeighbours() -> some View {
        GlassEffectContainer(spacing: 0) { self }
            // Else the first button takes the frame of the whole row after the row was hidden from VoiceOver.
            .accessibilityElement(children: .contain)
    }
}
