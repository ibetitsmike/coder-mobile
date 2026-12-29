import CoderModels
import Foundation

extension AutomationTexts {
    public func problem(_ problem: AutomationFormProblem) -> String {
        let key: String
        switch problem {
        case .nameMissing: key = "problem.nameMissing"
        case .nameLong: key = "problem.nameLong"
        case .promptMissing: key = "problem.promptMissing"
        case .promptLong: key = "problem.promptLong"
        case .zeroCharacter: key = "problem.zeroCharacter"
        case .daysMissing: key = "problem.daysMissing"
        case .fiveFields: key = "problem.fiveFields"
        case .zoneMissing: key = "problem.zoneMissing"
        case .modelMissing: key = "problem.modelMissing"
        case .chatMissing: key = "problem.chatMissing"
        case .organizationMissing: key = "problem.organizationMissing"
        }
        return L10n.string(key)
    }

    public func field(_ field: AutomationField) -> String {
        switch field {
        case .organization: return L10n.string("form.organization")
        case .name: return L10n.string("form.name")
        case .prompt: return L10n.string("form.prompt")
        case .schedule: return L10n.string("form.schedule")
        case .timeZone: return L10n.string("form.timeZone")
        case .model: return L10n.string("page.model")
        case .project: return L10n.string("page.project")
        case .chat: return L10n.string("form.chat")
        }
    }

    public func saveResult(
        _ result: AutomationSaveResult?, isCreating: Bool, name: String
    ) -> String? {
        switch result {
        case nil, .saved:
            return nil
        case .notSaved(let message, let detail):
            let server = [message, detail].compactMap { $0 }.filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.joined(separator: " ")
            if !server.isEmpty { return server }
            return L10n.string(isCreating ? "form.createFailed" : "form.saveFailed")
        case .notYet: return L10n.string("form.notYet")
        case .mayExist: return L10n.string("form.mayExist")
        case .lost: return L10n.string("form.lost")
        case .gone: return L10n.format("report.gone", locale: locale, name)
        case .unavailable: return L10n.string("list.unavailable")
        }
    }

    public func savedReport(
        missing: Set<AutomationField>, isPaused: Bool, name: String
    ) -> String? {
        let order: [AutomationField] = [
            .name, .prompt, .organization, .schedule, .timeZone, .model, .project, .chat
        ]
        let labels = order.filter { missing.contains($0) }.map { field($0) }
        var parts: [String] = []
        if !labels.isEmpty {
            parts.append(L10n.format(
                "report.notSaved", locale: locale, labels.joined(separator: ", ")
            ))
        }
        if isPaused {
            parts.append(L10n.format("report.pausedNow", locale: locale, name))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
