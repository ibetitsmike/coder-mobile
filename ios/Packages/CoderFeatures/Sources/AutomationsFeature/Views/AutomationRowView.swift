import CoderModels
import DesignKit
import Foundation
import SwiftUI

/// One automation (DECISIONS O19): its state as a symbol, the name, and one
/// line with the schedule and the last run.
struct AutomationRowView: View {
    let automation: Automation
    let userID: String
    let now: Date
    /// What the app does with it now.
    let running: AutomationAct?
    private let texts = AutomationTexts()
    @ScaledMetric(relativeTo: .body) private var titleHeight: CGFloat = 20

    var body: some View {
        HStack(alignment: .top, spacing: CoderMetrics.space12) {
            symbol.frame(width: 20, height: titleHeight).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: automation.name)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: nil)
                line
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(1, atAccessibilitySizes: nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    @ViewBuilder private var symbol: some View {
        switch AutomationMark(automation, isRunning: running != nil) {
        case .working: WorkingSpinner(color: CoderColor.contentSecondary)
        case .paused: PauseGlyph().foregroundStyle(CoderColor.warning)
        case .ended: image("exclamationmark.triangle", CoderColor.warning)
        case .failed: image("exclamationmark.triangle", CoderColor.destructive)
        case .accepted: image("checkmark", CoderColor.contentSecondary)
        case .waits: image("clock", CoderColor.contentSecondary)
        }
    }

    private func image(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 16)).foregroundStyle(color)
    }

    private var line: Text {
        // The space before the dot does not break, so no line starts with it.
        let schedule = Text(verbatim: texts.scheduleLine(automation, hidesOwnZone: true) + "\u{00A0}· ")
        if automation.detail == .ended {
            return Text("\(schedule)\(Text(verbatim: L10n.string("detail.ended")).foregroundStyle(CoderColor.warning))")
        }
        let run = Text(verbatim: texts.shortRun(automation.lastRun, now: now))
        guard automation.lastRun?.outcome == .refused else { return Text("\(schedule)\(run)") }
        return Text("\(schedule)\(run.foregroundStyle(CoderColor.destructive))")
    }

    private var spoken: String {
        var parts = [automation.name]
        if let running { parts.append(texts.progress(running)) }
        parts.append(texts.scheduleLine(automation))
        if let detail = texts.detail(automation, now: now) { parts.append(detail) }
        parts.append(texts.run(automation.lastRun, of: automation, now: now))
        if let reason = texts.reason(automation.lastRun) { parts.append(reason) }
        if automation.ownerID != userID {
            parts.append(L10n.format("row.owner", automation.ownerName ?? automation.ownerID))
        }
        return parts.joined(separator: ", ")
    }
}

enum AutomationMark: Equatable {
    case working, paused, ended, failed, accepted, waits

    init(_ automation: Automation, isRunning: Bool) {
        if isRunning {
            self = .working
        } else if !automation.isEnabled {
            self = .paused
        } else if automation.detail == .ended {
            self = .ended
        } else {
            switch automation.lastRun?.outcome {
            case .refused: self = .failed
            case .accepted: self = .accepted
            default: self = .waits
            }
        }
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
    var isFlat = false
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
        .noticeRow(isFlat: isFlat)
    }
}

extension View {
    /// Flat in the list of automations, on a card in a form and on a page.
    @ViewBuilder func noticeRow(isFlat: Bool) -> some View {
        if isFlat { flatRow() } else { surfaceListRow() }
    }
}
