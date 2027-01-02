import DesignKit
import SwiftUI

extension ContainerValues {
    @Entry var stepKind = StepKind.row
    /// The tool calls that the row stands for.
    @Entry var stepToolIDs: [String] = []
}

struct StepsList<Content: View>: View {
    /// The tool calls that the closed card shows.
    var previewIDs: Set<String> = []
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.stepsWindow) private var window
    @ScaledMetric(relativeTo: .footnote) private var scaledSymbol = StepRowMetrics.symbol

    private var scale: CGFloat { min(22, scaledSymbol) / StepRowMetrics.symbol }
    private var column: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 0 : StepRowMetrics.iconWidth * scale + StepRowMetrics.iconSpacing
    }

    var body: some View {
        Group(subviews: content) { subviews in
            let spacing = StepSpacing.all(for: subviews.map(\.containerValues.stepKind))
            StepsListLayout(window: window) {
                ForEach(Array(zip(subviews, spacing)), id: \.0.id) { subview, stepSpacing in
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
                    .layoutValue(key: IsPreviewRow.self, value: !previewIDs.isDisjoint(with: subview.containerValues.stepToolIDs))
                }
            }
        }
    }
}
