import DesignKit
import SwiftUI

struct SettingsLayer<Page: View>: View {
    let isShown: Bool
    /// Only at the root; a pushed page has the system's own swipe.
    let canSwipe: Bool
    let onClose: () -> Void
    @ViewBuilder var page: Page

    @State private var drag: CGFloat = 0
    @GestureState private var isDragging = false
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isShown {
                page
                    .background(CoderColor.surfacePrimary.ignoresSafeArea())
                    .offset(x: drag)
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape, onClose)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: isShown)
        .overlay(alignment: .leading) {
            if isShown, canSwipe {
                Color.clear
                    .frame(width: 16)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .gesture(
                        DragGesture(minimumDistance: 10, coordinateSpace: .global)
                            .updating($isDragging) { _, dragging, _ in dragging = true }
                            .onChanged { value in
                                drag = max(0, value.translation.width)
                            }
                            .onEnded { value in
                                if value.predictedEndTranslation.width > width / 2 { onClose() }
                            }
                    )
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Also when the system cancels the swipe, which ends without `onEnded`.
        .onChange(of: isDragging) { _, dragging in
            if !dragging, isShown { withAnimation(reduceMotion ? nil : .snappy) { drag = 0 } }
        }
        .onChange(of: isShown) { _, shown in
            if shown { drag = 0 }
        }
    }
}
