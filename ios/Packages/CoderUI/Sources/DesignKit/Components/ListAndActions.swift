import SwiftUI

extension View {
    /// A grouped row on the surface color with the `k-row` padding (docs/09).
    public func surfaceListRow(minHeight: CGFloat = CoderMetrics.rowMinHeight, background: Color = CoderColor.surfaceSecondary) -> some View {
        surfaceListRow(minHeight: minHeight) { background }
    }

    /// A row of the four places. In the regular layout it is part of an outlined card.
    public func listRow(_ position: CardPosition, isSelected: Bool, in layout: ShellLayout) -> some View {
        surfaceListRow {
            if layout == .regular {
                CardRowBackground(position, isSelected: isSelected)
            } else {
                isSelected ? CoderColor.surfaceQuaternary.opacity(0.5) : CoderColor.surfaceSecondary
            }
        }
        .listRowSeparator(layout == .regular ? .hidden : .automatic)
    }

    private func surfaceListRow(minHeight: CGFloat = CoderMetrics.rowMinHeight, @ViewBuilder background: () -> some View) -> some View {
        let verticalInset: CGFloat = 10
        return self.frame(minHeight: minHeight - 2 * verticalInset)
            .listRowInsets(EdgeInsets(
                top: verticalInset, leading: CoderMetrics.space16,
                bottom: verticalInset, trailing: CoderMetrics.space16
            ))
            .listRowBackground(background())
            .listRowSeparatorTint(CoderColor.border)
    }

    /// The one primary action on a screen: the web's filled
    /// `surface-invert-primary` button with `content-invert` text.
    public func primaryActionStyle(controlSize: ControlSize = .extraLarge) -> some View {
        self
            .buttonStyle(.borderedProminent)
            .modifier(ActionButtonShape())
            .controlSize(controlSize)
            .tint(CoderColor.surfaceInvertPrimary)
            .modifier(PrimaryActionForeground())
    }

    /// A button inside a card: the web's `outline` variant.
    public func outlineActionStyle(border: Color = CoderColor.border) -> some View {
        buttonStyle(OutlineActionButtonStyle(border: border))
    }

    /// Secondary action: the system bordered button, filled like the
    /// design's `k-btn quiet`. The outlined `k-btn sec` is
    /// `outlineActionStyle(border: CoderColor.borderSecondary)`.
    public func secondaryActionStyle(controlSize: ControlSize = .extraLarge) -> some View {
        self
            .buttonStyle(.bordered)
            .modifier(ActionButtonShape())
            .controlSize(controlSize)
            .tint(CoderColor.contentPrimary)
    }

    /// A destructive action beside others, such as Remove next to Save:
    /// the system bordered button in the destructive tint.
    public func destructiveActionStyle(controlSize: ControlSize = .extraLarge) -> some View {
        self
            .buttonStyle(.bordered)
            .modifier(ActionButtonShape())
            .controlSize(controlSize)
            .tint(CoderColor.destructive)
    }
}

/// A disabled bordered-prominent button has a dark system fill even when
/// its enabled tint is light. Its label and spinner need light ink too.
private struct PrimaryActionForeground: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(isEnabled ? CoderColor.contentInvert : CoderColor.contentPrimary)
    }
}

/// A capsule, except at accessibility sizes: there a short capsule's label
/// wraps to a word a line and the capsule closes into a circle, so the
/// button takes the full width, to wrap as little as it can, in a rounded
/// rectangle that keeps a button's shape at any height.
struct ActionButtonShape: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content
                .buttonBorderShape(.roundedRectangle(radius: CoderMetrics.cardRadius))
                .buttonSizing(.flexible)
        } else {
            content.buttonBorderShape(.capsule)
        }
    }
}

/// The web `outline` button: no fill, a `border` outline and
/// `content-primary` text (`components/Button/Button.tsx`). It draws its own
/// shape, which `buttonBorderShape` does not reach, so it follows
/// `ActionButtonShape` itself: a capsule, a rounded rectangle at
/// accessibility sizes (a three-line capsule read as a lozenge).
struct OutlineActionButtonStyle: ButtonStyle {
    let border: Color
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            outlined(configuration, in: RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
        } else {
            outlined(configuration, in: Capsule())
        }
    }

    private func outlined(_ configuration: Configuration, in shape: some InsettableShape) -> some View {
        configuration.label
            .foregroundStyle(CoderColor.contentPrimary)
            .frame(minHeight: 52)
            .padding(.horizontal, CoderMetrics.space16)
            .background(shape.fill(configuration.isPressed ? CoderColor.surfaceTertiary : .clear))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// A label that fills the button's width, in the button font.
public struct ActionLabel: View {
    let title: String
    var systemImage: String?
    var isLoading: Bool
    var spinnerTint: Color
    @Environment(\.isEnabled) private var isEnabled

    public init(title: String, systemImage: String? = nil, isLoading: Bool = false, spinnerTint: Color = CoderColor.contentInvert) {
        self.title = title
        self.systemImage = systemImage
        self.isLoading = isLoading
        self.spinnerTint = spinnerTint
    }

    public var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            if isLoading {
                ProgressView().controlSize(.small).tint(isEnabled ? spinnerTint : CoderColor.contentPrimary)
            } else if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(CoderTextStyle.rowTitle.font(size: 17))
        .frame(maxWidth: .infinity)
    }
}
