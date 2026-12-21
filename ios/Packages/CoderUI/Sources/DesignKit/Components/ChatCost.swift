import Foundation
import SwiftUI

/// `formatCostMicros` (`site/src/utils/currency.ts`): sub-cent totals keep
/// four decimals, everything else is USD with two.
public func formatCostMicros(_ micros: Int64) -> String {
    let dollars = Double(abs(micros)) / 1_000_000
    let rounded4 = (dollars * 10_000).rounded() / 10_000
    let sign = micros < 0 ? "-" : ""
    if rounded4 > 0, rounded4 < 0.01 {
        return sign + "$" + fixedDigits(dollars, 4)
    }
    return sign + "$" + groupedDollars(dollars)
}

/// `formatBudgetUSD` (`site/src/utils/currency.ts:31-34`): whole-dollar USD
/// for budgets, with cents only when the amount has them, such as "$1,345"
/// or "$12.5".
public func formatBudgetUSD(_ micros: Int64) -> String {
    (Decimal(micros) / 1_000_000).formatted(
        .currency(code: "USD")
            .locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(0...2))
            .rounded(rule: .toNearestOrAwayFromZero)
    )
}

private func fixedDigits(_ value: Double, _ digits: Int) -> String {
    String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
}

private func groupedDollars(_ dollars: Double) -> String {
    let parts = fixedDigits(dollars, 2).split(separator: ".", omittingEmptySubsequences: false)
    var whole = String(parts[0])
    var grouped = ""
    while whole.count > 3 {
        let cut = whole.index(whole.endIndex, offsetBy: -3)
        grouped = "," + whole[cut...] + grouped
        whole = String(whole[..<cut])
    }
    return whole + grouped + "." + String(parts.count > 1 ? parts[1] : "00")
}

/// `ChatCostTooltip`: what the icon after a cost explains.
public enum ChatCostNote: Equatable, Sendable {
    case estimated
    case incomplete(unpricedRequestCount: Int64)

    public init(unpricedRequestCount: Int64) {
        self = unpricedRequestCount > 0 ? .incomplete(unpricedRequestCount: unpricedRequestCount) : .estimated
    }

    public var accessibilityLabel: String {
        switch self {
        case .estimated: DK.string("cost.about")
        case .incomplete: DK.string("cost.incomplete")
        }
    }

    public var message: String {
        switch self {
        case .estimated: DK.string("cost.estimated")
        case .incomplete(1): DK.string("cost.unpriced.one")
        case .incomplete(let count): DK.format("cost.unpriced.many", count)
        }
    }
}

/// A formatted cost with `ChatCostTooltip`'s icon. A tap shows the note in a
/// popover above, the web's `side="top"`.
public struct ChatCostValue: View {
    public enum Style: Sendable {
        /// Plain text in the surrounding style (the Summary tab).
        case plain
        /// The small badge of a project chat row (`ProjectChatCost`).
        case badge
    }

    let total: String
    let note: ChatCostNote
    let style: Style
    @State private var showsNote = false

    public init(total: String, note: ChatCostNote, style: Style = .plain) {
        self.total = total
        self.note = note
        self.style = style
    }

    public var body: some View {
        Button {
            showsNote = true
        } label: {
            label
                .frame(minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(total), \(note.accessibilityLabel)")
        .accessibilityHint(note.message)
        .popover(isPresented: $showsNote, arrowEdge: .bottom) {
            Text(note.message)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: 280)
                .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder private var label: some View {
        switch style {
        case .plain:
            HStack(spacing: 6) {
                Text(verbatim: total)
                icon.font(.system(size: 13))
            }
        case .badge:
            HStack(spacing: 4) {
                Text(verbatim: total)
                    .coderTextStyle(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CoderColor.contentSecondary)
                icon.font(.system(size: 11))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            // The rows sit on a secondary-surface card, so the badge takes
            // the web's hover fill to stay visible.
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfaceTertiary))
        }
    }

    @ViewBuilder private var icon: some View {
        switch note {
        case .estimated:
            Image(systemName: "info.circle").foregroundStyle(CoderColor.contentSecondary)
        case .incomplete:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(CoderColor.borderWarning)
        }
    }
}
