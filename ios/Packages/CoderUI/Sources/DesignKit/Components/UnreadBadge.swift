import SwiftUI

/// `UnreadBadge` (`UnreadBadge.tsx`): the unread count in a red capsule,
/// as the system badges a tab. The caller caps the label ("99+").
public struct UnreadBadge: View {
    let label: String
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 18

    public init(label: String) {
        self.label = label
    }

    public var body: some View {
        Text(verbatim: label)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(minWidth: height, minHeight: height)
            .background(Capsule().fill(Color.red))
            .fixedSize()
    }
}
