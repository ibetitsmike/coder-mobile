import DesignKit
import SwiftUI

public struct UsagePanelRows: View {
    let model: UsageIndicatorModel

    public init(model: UsageIndicatorModel) { self.model = model }
    public var body: some View {
        VStack(spacing: 0) {
            ForEach(model.panelRows) { row in
                Rectangle().fill(CoderColor.border).frame(height: 1)
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(verbatim: row.title).coderTextStyle(.callout).foregroundStyle(CoderColor.contentPrimary).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: row.value).coderTextStyle(.caption).foregroundStyle(row.severity == .normal ? CoderColor.contentPrimary : row.severity.color).lineLimit(1)
                        }
                        VStack(alignment: .leading) {
                            Text(verbatim: row.title).coderTextStyle(.callout).foregroundStyle(CoderColor.contentPrimary)
                            Text(verbatim: row.value).coderTextStyle(.caption).foregroundStyle(row.severity == .normal ? CoderColor.contentPrimary : row.severity.color)
                        }
                    }
                    UsageBar(percent: row.percent, color: row.severity.color).accessibilityHidden(true)
                }
                .padding(.horizontal, CoderMetrics.space16)
                .padding(.vertical, CoderMetrics.space12)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
