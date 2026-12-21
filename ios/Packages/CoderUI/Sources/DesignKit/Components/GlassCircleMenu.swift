import SwiftUI

/// The round glass "more" button of the regular headers. The 44 pt frame
/// and hit shape sit inside the menu's label: framed outside it, only the
/// glyph opens the menu and a tap beside it misses.
public struct GlassCircleMenu<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, Circle())
        .glassEffect(.regular.interactive(), in: Circle())
    }
}
