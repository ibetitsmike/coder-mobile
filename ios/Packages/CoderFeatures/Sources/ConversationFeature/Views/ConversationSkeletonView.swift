import DesignKit
import SwiftUI

/// `ChatConversationSkeleton` (`AgentsSkeletons.tsx:94-128`): two user
/// bubbles, each followed by assistant lines, pulsing like the web's
/// `Skeleton` (`animate-pulse`, `bg-surface-tertiary`).
struct ConversationSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            bubble(fraction: 2.0 / 3)
            lines([1, 5.0 / 6, 4.0 / 6])
            bubble(fraction: 1.0 / 2)
                .padding(.top, 12)
            lines([1, 5.0 / 6, 4.0 / 6, 1, 3.0 / 5])
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space24)
        .opacity(isDimmed ? 0.5 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 1).repeatForever(autoreverses: true)) {
                isDimmed = true
            }
        }
        .accessibilityRepresentation { ProgressView() }
    }

    private func bubble(fraction: CGFloat) -> some View {
        row(fraction: fraction, height: 40, cornerRadius: 8, alignment: .trailing)
    }

    private func lines(_ fractions: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(fractions.indices, id: \.self) { index in
                row(fraction: fractions[index], height: 16, cornerRadius: 6, alignment: .leading)
            }
        }
    }

    private func row(fraction: CGFloat, height: CGFloat, cornerRadius: CGFloat, alignment: Alignment) -> some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(CoderColor.surfaceTertiary)
                .frame(width: geometry.size.width * fraction)
                .frame(maxWidth: .infinity, alignment: alignment)
        }
        .frame(height: height)
    }
}
