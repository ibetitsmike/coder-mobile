import CoderModels
import SwiftUI

extension UsageSeverity {
    /// `severityTextClasses` and `severityProgressClasses`
    /// (`UsageIndicator.tsx:186-196`, `UsageBar.tsx:4-8`).
    public var color: Color {
        switch self {
        case .normal: CoderColor.contentSecondary
        case .warning: CoderColor.warning
        case .exceeded: CoderColor.destructive
        }
    }
}

/// `SvgRingProgress`: a track and a round-capped arc from 12 o'clock.
public struct RingProgress: View {
    let percent: Double
    let lineWidth: CGFloat
    let color: Color

    public init(percent: Double, lineWidth: CGFloat = 1, color: Color) {
        self.percent = percent
        self.lineWidth = lineWidth
        self.color = color
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(CoderColor.surfaceTertiary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clampPercentage(percent) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// `UsageBar`: a 6 pt rounded track with a severity fill.
public struct UsageBar: View {
    let percent: Double
    let color: Color

    public init(percent: Double, color: Color) {
        self.percent = percent
        self.color = color
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(CoderColor.surfaceTertiary)
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * clampPercentage(percent) / 100)
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
    }
}
