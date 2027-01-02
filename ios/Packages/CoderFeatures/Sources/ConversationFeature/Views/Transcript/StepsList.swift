import DesignKit
import SwiftUI

extension ContainerValues {
    @Entry var stepKind = StepKind.row
    /// The tool calls that the row stands for.
    @Entry var stepToolIDs: [String] = []
}

struct StepsList<Content: View>: View {
    /// The tool calls that the closed card shows. The list starts there after a tap.
    var previewIDs: Set<String> = []
    var opensWithMotion = false
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var scaledSymbol = StepRowMetrics.symbol

    @State private var progress: CGFloat?
    @State private var showsAll: Bool?

    private var scale: CGFloat { min(22, scaledSymbol) / StepRowMetrics.symbol }
    private var column: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 0 : StepRowMetrics.iconWidth * scale + StepRowMetrics.iconSpacing
    }

    var body: some View {
        Group(subviews: content) { subviews in
            let spacing = StepSpacing.all(for: subviews.map(\.containerValues.stepKind))
            StepsListLayout(progress: progress ?? (opensWithMotion ? 0 : 1)) {
                ForEach(Array(zip(subviews, spacing)), id: \.0.id) { subview, stepSpacing in
                    let isPreview = !previewIDs.isDisjoint(with: subview.containerValues.stepToolIDs)
                    Group {
                    if subview.containerValues.stepKind == .text {
                        subview
                            .padding(.leading, column)
                            .padding(.top, stepSpacing.top)
                            .padding(.bottom, stepSpacing.bottom)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        subview
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) {
                                if stepSpacing.hasLine {
                                    Rectangle()
                                        .fill(CoderColor.borderSecondary.opacity(0.6))
                                        .frame(height: 1)
                                }
                            }
                    }
                    }
                    .opacity(isPreview || showsAll ?? !opensWithMotion ? 1 : 0)
                    .layoutValue(key: IsPreviewRow.self, value: isPreview)
                }
            }
            .onAppear {
                guard opensWithMotion, progress == nil else { return }
                let (a, b, c, d) = StepsMotion.curve
                withAnimation(.timingCurve(a, b, c, d, duration: StepsMotion.opening)) { progress = 1 }
                withAnimation(.easeOut(duration: 0.18)) { showsAll = true }
            }
        }
    }
}
