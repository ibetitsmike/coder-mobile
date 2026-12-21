import SwiftUI

/// Two parts side by side, the trailing one under the leading one at the
/// accessibility sizes when they no longer fit on one line, so neither is
/// squeezed into a narrow column that breaks words ("Create" over "d:").
/// A wide screen keeps them side by side at every size.
public struct StackingRow<Leading: View, Trailing: View>: View {
    let alignment: VerticalAlignment
    let spacing: CGFloat?
    let fills: Bool
    let spacerMinLength: CGFloat?
    let stackedSpacing: CGFloat
    let leading: Leading
    let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameter fills: a spacer between the parts, at least
    ///   `spacerMinLength` wide, pushes the trailing one to the end.
    public init(
        alignment: VerticalAlignment = .center,
        spacing: CGFloat? = nil,
        fills: Bool = false,
        spacerMinLength: CGFloat? = nil,
        stackedSpacing: CGFloat = 2,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.fills = fills
        self.spacerMinLength = spacerMinLength
        self.stackedSpacing = stackedSpacing
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                row
                VStack(alignment: .leading, spacing: stackedSpacing) {
                    leading
                    trailing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: alignment, spacing: spacing) {
            leading
            if fills {
                Spacer(minLength: spacerMinLength)
            }
            trailing
        }
    }
}
