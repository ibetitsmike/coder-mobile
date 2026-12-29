import CoderModels
import DesignKit
import Foundation
import SwiftUI

struct AutomationRowView: View {
    let automation: Automation
    let userID: String
    let now: Date
    private let texts = AutomationTexts()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: automation.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(2)
            Text(verbatim: texts.scheduleLine(automation))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            if let detail = texts.detail(automation, now: now) {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(
                        automation.detail == .paused || automation.detail == .ended
                            ? CoderColor.warning : CoderColor.contentSecondary
                    )
            }
            AutomationRunLine(run: automation.lastRun, automation: automation, now: now)
            if let reason = texts.reason(automation.lastRun) {
                Text(verbatim: reason)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if automation.ownerID != userID {
                Text(verbatim: L10n.format("row.owner", automation.ownerName ?? automation.ownerID))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AutomationRunLine: View {
    let run: AutomationRun?
    let automation: Automation
    let now: Date
    private let texts = AutomationTexts()

    var body: some View {
        let symbol: String?
        let color: Color
        switch run?.outcome {
        case .some(.accepted):
            symbol = "checkmark"
            color = CoderColor.success
        case .some(.refused):
            symbol = "xmark"
            color = CoderColor.destructive
        case .some(.skipped):
            symbol = "minus"
            color = CoderColor.warning
        default:
            symbol = nil
            color = CoderColor.contentSecondary
        }
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .accessibilityHidden(true)
            }
            Text(verbatim: texts.run(run, of: automation, now: now))
        }
        .coderTextStyle(.caption)
        .foregroundStyle(color)
    }
}

struct AutomationFailureRow: View {
    let text: String
    let onRetry: () -> Void

    var body: some View {
        StackingRow(fills: true, stackedSpacing: CoderMetrics.space8) {
            Text(verbatim: text)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Button(L10n.string("action.retry"), action: onRetry)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentLink)
                .buttonStyle(.plain)
        }
        .surfaceListRow()
    }
}
