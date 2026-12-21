import SwiftUI

/// A card's leading mark and its text: side by side, or at accessibility
/// sizes the mark above, so the text takes the card's full width instead
/// of wrapping a word or two a line beside the scaled mark.
public struct CardIconStack<Icon: View, Content: View>: View {
    let alignment: VerticalAlignment
    let spacing: CGFloat
    let icon: Icon
    let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        alignment: VerticalAlignment = .top,
        spacing: CGFloat = CoderMetrics.space8,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder content: () -> Content
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.icon = icon()
        self.content = content()
    }

    public var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout {
            icon
            content
        }
    }
}
