import CoderModels
import Foundation

public struct AutomationActionRow: Hashable, Sendable, Identifiable {
    public let act: AutomationAct
    public let reason: String?
    public var id: AutomationAct { act }
    public var isEnabled: Bool { reason == nil }
}

public enum AutomationQuestion: Hashable, Sendable {
    case run, delete
}

public enum AutomationReportTone: Hashable, Sendable {
    case neutral, warning, destructive
}

extension AutomationActionRow {
    public static func rows(
        for automation: Automation,
        access: AutomationAccess?,
        accessFailed: Bool,
        userID: String,
        isOffline: Bool,
        running: AutomationAct?
    ) -> [AutomationActionRow] {
        let actions = AutomationActions(automation: automation, access: access, userID: userID)
        let toggle: AutomationAct = automation.isEnabled ? .pause : .resume
        let acts: [AutomationAct] = [.run, toggle, .delete]

        func reason(_ act: AutomationAct) -> String? {
            if isOffline { return L10n.string("act.offline") }
            if running != nil { return L10n.string("act.running") }
            guard let access else {
                return L10n.string(accessFailed ? "act.accessFailed" : "act.accessChecking")
            }
            switch act {
            case .run:
                guard let block = actions.runBlock else { return nil }
                switch block {
                case .notOwner:
                    let key = automation.ownerID == userID ? "act.noPermission" : "act.runNotOwner"
                    return L10n.string(key)
                case .event:
                    return L10n.string("act.runEvent")
                case .paused:
                    return L10n.string("act.runPaused")
                case .unknown:
                    return L10n.string("act.noPermission")
                }
            case .pause, .resume:
                if actions.canToggle { return nil }
                if act == .resume, access.update {
                    if case .unknown(_) = automation.kind {
                        return L10n.string("act.unknownKind")
                    }
                }
                return L10n.string("act.noPermission")
            case .delete:
                return actions.canDelete ? nil : L10n.string("act.noPermission")
            }
        }

        return acts.map { AutomationActionRow(act: $0, reason: reason($0)) }
    }

    public static func editReason(
        for automation: Automation,
        access: AutomationAccess?,
        accessFailed: Bool,
        userID: String,
        isOffline: Bool,
        running: AutomationAct?
    ) -> String? {
        if isOffline { return L10n.string("act.offline") }
        if running != nil { return L10n.string("act.running") }
        guard let access else {
            return L10n.string(accessFailed ? "act.accessFailed" : "act.accessChecking")
        }
        let actions = AutomationActions(automation: automation, access: access, userID: userID)
        if actions.canEdit { return nil }
        if automation.ownerID != userID {
            return L10n.string("act.editNotOwner")
        }
        if case .unknown(_) = automation.kind, access.update {
            return L10n.string("act.unknownKind")
        }
        return L10n.string("act.noPermission")
    }
}

extension AutomationTexts {
    public func label(_ act: AutomationAct) -> String {
        switch act {
        case .run: L10n.string("act.run")
        case .pause: L10n.string("act.pause")
        case .resume: L10n.string("act.resume")
        case .delete: L10n.string("act.delete")
        }
    }

    public func progress(_ act: AutomationAct) -> String {
        switch act {
        case .run: L10n.string("act.run.progress")
        case .pause: L10n.string("act.pause.progress")
        case .resume: L10n.string("act.resume.progress")
        case .delete: L10n.string("act.delete.progress")
        }
    }

    public func question(
        _ question: AutomationQuestion,
        _ automation: Automation,
        isUnsure: Bool,
        userID: String
    ) -> (title: String, message: String) {
        let title: String
        var message: String
        switch question {
        case .run:
            title = L10n.format("question.run", locale: locale, automation.name)
            switch automation.target {
            case .newChat:
                message = L10n.string("question.run.newChat")
            case .existingChat(_, let chatTitle, _, let isReadable):
                if isReadable && !chatTitle.isEmpty {
                    message = L10n.format("question.run.chat", locale: locale, chatTitle)
                } else {
                    message = L10n.string("question.run.chatUntitled")
                }
            case .unknown:
                message = L10n.string("question.run.unknown")
            }
            if isUnsure {
                message = pair(message, L10n.string("question.run.unsure"))
            }
        case .delete:
            title = L10n.format("question.delete", locale: locale, automation.name)
            message = L10n.string("question.delete.message")
            if automation.ownerID != userID, let ownerName = automation.ownerName {
                let owner = L10n.format("question.delete.owner", locale: locale, ownerName)
                message = pair(owner, message)
            }
        }
        return (title: title, message: message)
    }

    public func report(
        _ report: AutomationReport,
        of automation: Automation?,
        now: Date,
        showsName: Bool
    ) -> String {
        var text: String
        var shouldName = false
        switch report.result {
        case .ran(let run):
            text = runReport(run)
            shouldName = true
        case .seenRun(let run):
            text = seenRunText(run, of: automation, now: now)
            shouldName = true
        case .mayHaveRun:
            text = L10n.string("report.mayHaveRun")
            shouldName = true
        case .savedWithout(let missing, let isPaused):
            text = savedReport(missing: missing, isPaused: isPaused, name: report.name) ?? ""
            shouldName = !missing.isEmpty && !isPaused
        case .notDone(let act, let message, let detail):
            var serverText: String?
            if let message, !message.isEmpty { serverText = message }
            if let detail, !detail.isEmpty {
                serverText = serverText.map { pair($0, detail) } ?? detail
            }
            if let serverText {
                text = serverText
                shouldName = true
            } else {
                text = L10n.format("report.notDone.\(actName(act))", locale: locale, report.name)
            }
        case .stillAs(let act):
            if act == .run {
                text = L10n.string("report.unknown")
            } else {
                text = L10n.format("report.stillAs.\(actName(act))", locale: locale, report.name)
            }
        case .lost(let act):
            if act == .run {
                text = L10n.string("report.unknown")
            } else {
                text = L10n.format("report.lost.\(actName(act))", locale: locale, report.name)
            }
        case .did(.delete):
            text = L10n.format("report.deleted", locale: locale, report.name)
        case .did:
            text = L10n.string("report.unknown")
        case .gone:
            text = L10n.format("report.gone", locale: locale, report.name)
        case .unavailable:
            text = L10n.string("list.unavailable")
            shouldName = true
        }
        if showsName && shouldName {
            return L10n.format("report.named", locale: locale, report.name, text)
        }
        return text
    }

    public func tone(_ result: AutomationActResult) -> AutomationReportTone {
        switch result {
        case .ran(let run):
            switch run.outcome {
            case .accepted: return .neutral
            case .refused: return .destructive
            default: return .warning
            }
        case .notDone:
            return .destructive
        case .savedWithout:
            return .warning
        case .did:
            return .neutral
        default:
            return .warning
        }
    }

    private func runReport(_ run: AutomationRun) -> String {
        let text: String
        switch run.outcome {
        case .accepted:
            return L10n.string("report.accepted")
        case .skipped:
            text = L10n.string("report.skipped")
        case .refused:
            text = L10n.string("report.failed")
        case .unknown:
            return L10n.format("report.other", locale: locale, outcome(run))
        }
        guard let reason = reason(run) else { return text }
        return pair(text, reason)
    }

    private func seenRunText(_ run: AutomationRun, of automation: Automation?, now: Date) -> String {
        let outcome = outcome(run)
        guard let at = run.at, let automation else {
            return L10n.format("report.seenRun.noDate", locale: locale, outcome)
        }
        return L10n.format("report.seenRun", locale: locale, outcome, date(at, of: automation, now: now))
    }

    private func actName(_ act: AutomationAct) -> String {
        switch act {
        case .run: "run"
        case .pause: "pause"
        case .resume: "resume"
        case .delete: "delete"
        }
    }

    private func pair(_ first: String, _ second: String) -> String {
        L10n.format("texts.pair", locale: locale, first, second)
    }
}
