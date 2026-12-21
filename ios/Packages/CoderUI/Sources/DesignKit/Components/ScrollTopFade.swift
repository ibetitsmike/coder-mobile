import SwiftUI

extension View {
    /// Fades scrolled content out under the navigation bar and status bar.
    /// On the design's near-black background the system's soft scroll edge
    /// effect leaves rows legible behind the floating glass buttons. Apply it
    /// to the scroll view; it shows only once content scrolls under the bar,
    /// so an expanded large title is never dimmed.
    public func scrollTopFade(_ color: Color = CoderColor.surfacePrimary) -> some View {
        modifier(ScrollTopFade(color: color))
    }
}

extension EnvironmentValues {
    /// How far below its top safe area edge `scrollTopFade` reaches, for a
    /// pane whose bar sits above it instead of in its safe area.
    @Entry public var scrollTopFadeInset: CGFloat = 0
}

private struct ScrollTopFade: ViewModifier {
    let color: Color
    @Environment(\.scrollTopFadeInset) private var inset
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, scrolled in
                isScrolled = scrolled
            }
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    let safeTop = proxy.safeAreaInsets.top
                    let height = safeTop + inset
                    LinearGradient(
                        stops: [
                            .init(color: color, location: 0),
                            .init(color: color, location: height > 0 ? 0.55 * safeTop / height : 0.55),
                            .init(color: color.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: height)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                }
                .opacity(isScrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isScrolled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}
