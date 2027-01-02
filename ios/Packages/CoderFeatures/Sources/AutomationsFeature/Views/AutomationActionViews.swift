import CoderModels
import DesignKit
import Foundation
import SwiftUI

struct AutomationActionButtons: View {
    let rows: [AutomationActionRow]
    let editReason: String?
    let onEdit: () -> Void
    let onChoose: (AutomationAct) -> Void
    private let texts = AutomationTexts()

    var body: some View {
        ForEach(rows) { row in
            Button(role: row.act == .delete ? .destructive : nil) {
                onChoose(row.act)
            } label: {
                Label(texts.label(row.act), systemImage: Self.image(row.act))
                if let reason = row.reason {
                    Text(verbatim: reason)
                }
            }
            .disabled(!row.isEnabled)
            if row.act == .run {
                Button(action: onEdit) {
                    Label(L10n.string("act.edit"), systemImage: "pencil")
                    if let editReason {
                        Text(verbatim: editReason)
                    }
                }
                .disabled(editReason != nil)
            }
        }
    }

    private static func image(_ act: AutomationAct) -> String {
        switch act {
        case .run, .resume: "play"
        case .pause: "pause"
        case .delete: "trash"
        }
    }
}

struct AutomationReportRow: View {
    let report: AutomationReport
    let automation: Automation?
    let showsName: Bool
    var isFlat = false
    let onOpenChat: (String) -> Void
    let onDismiss: () -> Void
    private let texts = AutomationTexts()

    var body: some View {
        let tone = texts.tone(report.result)
        let symbol: String
        let color: Color
        switch tone {
        case .neutral:
            symbol = "checkmark.circle"
            color = CoderColor.success
        case .warning:
            symbol = "exclamationmark.triangle"
            color = CoderColor.warning
        case .destructive:
            symbol = "xmark.octagon"
            color = CoderColor.destructive
        }
        return HStack(alignment: .top, spacing: CoderMetrics.space8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: reportText(report))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .ran(let run) = report.result,
                   let chatID = run.chatID, UUID(uuidString: chatID) != nil {
                    Button(L10n.string("page.openChat")) { onOpenChat(chatID) }
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentLink)
                        .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            Button { onDismiss() } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string("report.dismiss"))
        }
        .noticeRow(isFlat: isFlat)
        .onAppear { AccessibilityNotification.Announcement(reportText(report)).post() }
        .onChange(of: report) { _, report in
            AccessibilityNotification.Announcement(reportText(report)).post()
        }
    }

    private func reportText(_ report: AutomationReport) -> String {
        texts.report(report, of: automation, now: .now, showsName: showsName)
    }
}

struct AutomationQuestionAlert: ViewModifier {
    @Binding var question: AsAsked?
    let acts: AutomationActs
    let userID: String
    let isUnsure: Bool
    private let texts = AutomationTexts()

    struct AsAsked {
        let kind: AutomationQuestion
        let automation: Automation
    }

    func body(content: Content) -> some View {
        let asked = question
        let text = asked.map {
            texts.question($0.kind, $0.automation, isUnsure: isUnsure, userID: userID)
        }
        return content.alert(
            text?.title ?? "",
            isPresented: Binding(
                get: { question != nil },
                set: { if !$0 { question = nil } }
            )
        ) {
            if let asked {
                Button(L10n.string("action.cancel"), role: .cancel) { question = nil }
                let act: AutomationAct = asked.kind == .run ? .run : .delete
                Button(texts.label(act), role: act == .delete ? .destructive : nil) {
                    acts.start(asked.automation, act)
                    question = nil
                }
            }
        } message: {
            if let text {
                Text(verbatim: text.message)
            }
        }
    }
}
