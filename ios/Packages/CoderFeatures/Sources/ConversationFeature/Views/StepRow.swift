import DesignKit
import SwiftUI

/// The columns and heights of the steps card, closed and open. Labels start 44 pt from the card's edge and times end 38 pt before the other one.
enum StepRowMetrics {
    static let padding: CGFloat = 14
    static let iconWidth: CGFloat = 20
    static let iconSpacing: CGFloat = 10
    static let trailingSlot: CGFloat = 14
    static let symbol: CGFloat = 15
    static let minHeight: CGFloat = 32
    static let headerHeight: CGFloat = 44
    static let footerHeight: CGFloat = 34
    static let verticalPadding: CGFloat = 3
}

struct StepFacts: View {
    var added = 0
    var removed = 0
    var badge: String?
    var signal: String?
    var policy = false
    var count: String?
    var time: String?

    @ScaledMetric(relativeTo: .caption) private var metaSize: CGFloat = 12.5

    var isEmpty: Bool {
        added == 0 && removed == 0 && badge == nil && signal == nil && !policy && count == nil && time == nil
    }

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(CoderColor.gitAddedBright) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(CoderColor.gitDeletedBright) }
            if let badge { StepErrorBadge(text: badge) }
            if let signal {
                Image(systemName: "stop.circle")
                Text(signal).font(.system(size: metaSize))
            }
            if policy { Image(systemName: "shield") }
            if let count { Text(count).font(.system(size: metaSize)) }
            if let time { Text(verbatim: time) }
        }
        .font(.system(size: metaSize, design: .monospaced))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

/// Every row of the steps card, so the closed and the open one cannot differ. Its symbols are up to 22 pt wide and are never clipped.
struct StepRow<Icon: View, Label: View, Slot: View>: View {
    let facts: StepFacts
    var minHeight = StepRowMetrics.minHeight
    var reservesSlot = true
    @ViewBuilder let icon: (CGFloat) -> Icon
    @ViewBuilder let label: () -> Label
    @ViewBuilder let slot: (CGFloat) -> Slot

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var scaledSymbol: CGFloat = StepRowMetrics.symbol
    @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13.5
    @ScaledMetric(relativeTo: .footnote) private var scaledHeight: CGFloat = StepRowMetrics.minHeight

    private var symbol: CGFloat { min(22, scaledSymbol) }
    private var scale: CGFloat { symbol / StepRowMetrics.symbol }

    var body: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .toolHeaderFirstLine : .center, spacing: StepRowMetrics.iconSpacing) {
            icon(symbol)
                .frame(width: StepRowMetrics.iconWidth * scale)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    label()
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .alignmentGuide(.toolHeaderFirstLine) { [capMiddle = labelSize * 0.36] in
                            $0[.firstTextBaseline] - capMiddle
                        }
                    if !facts.isEmpty { facts }
                }
            } else {
                label()
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !facts.isEmpty { facts.layoutPriority(1) }
            }
            if reservesSlot {
                ZStack { slot(symbol) }
                    .frame(width: StepRowMetrics.trailingSlot * scale)
            }
        }
        .font(.system(size: labelSize))
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.vertical, StepRowMetrics.verticalPadding)
        .frame(minHeight: minHeight * scaledHeight / StepRowMetrics.minHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct StepSlotChevron: View {
    let isExpanded: Bool
    let size: CGFloat

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 0.72 * size, weight: .semibold))
            .foregroundStyle(CoderColor.contentSecondary)
            .disclosureRotation(isExpanded: isExpanded)
            .accessibilityHidden(true)
    }
}
