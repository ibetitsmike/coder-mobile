import DesignKit
import SwiftUI

extension ContainerValues {
    @Entry var stepKind = StepKind.row
}

struct StepsList<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var scaledSymbol = StepRowMetrics.symbol

    private var scale: CGFloat { min(22, scaledSymbol) / StepRowMetrics.symbol }
    private var column: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 0 : StepRowMetrics.iconWidth * scale + StepRowMetrics.iconSpacing
    }

    var body: some View {
        Group(subviews: content) { subviews in
            let spacing = StepSpacing.all(for: subviews.map(\.containerValues.stepKind))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(zip(subviews, spacing)), id: \.0.id) { subview, stepSpacing in
                    if subview.containerValues.stepKind == .text {
                        subview
                            .padding(.leading, column)
                            .padding(.top, stepSpacing.top)
                            .padding(.bottom, stepSpacing.bottom)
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
            }
        }
    }
}
