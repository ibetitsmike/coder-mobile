import CoderAPI
import CoderModels
import Foundation
import Observation

public struct AutomationEdited: Codable, Hashable, Sendable {
    public var organizationID: String
    public var id: String
    public var kind: AutomationKind
    public var isEnabled: Bool
    public var ownerID: String

    public init(_ automation: Automation) {
        organizationID = automation.organizationID
        id = automation.id
        kind = automation.kind
        isEnabled = automation.isEnabled
        ownerID = automation.ownerID
    }

    public var ref: AutomationRef {
        AutomationRef(organizationID: organizationID, id: id)
    }
}

public struct AutomationDraft: Codable, Hashable, Sendable {
    public var form: AutomationForm
    public var starting: AutomationForm
    public var edited: AutomationEdited?
    public var isUnsure: Bool
}

public enum AutomationSaveResult: Hashable, Sendable {
    case saved(Automation, missing: Set<AutomationField>, isPaused: Bool)
    case notSaved(message: String?, detail: String?)
    case mayExist, notYet, lost, gone, unavailable
}

@MainActor
@Observable
public final class AutomationEditor: Identifiable {
    @ObservationIgnored private let feed: AutomationFeed

    public nonisolated let id = UUID()
    public let isCreating: Bool
    public private(set) var edited: AutomationEdited?
    public private(set) var starting: AutomationForm
    public private(set) var isSaving = false
    public private(set) var isUnsure = false
    public private(set) var result: AutomationSaveResult?
    public private(set) var fieldErrors: [AutomationField: String] = [:]

    public var form: AutomationForm {
        didSet {
            let changed = Self.changedFields(oldValue, form)
            fieldErrors = fieldErrors.filter { !changed.contains($0.key) }
        }
    }

    public convenience init(feed: AutomationFeed, creating form: AutomationForm) {
        self.init(feed: feed, draft: AutomationDraft(
            form: form, starting: form, edited: nil, isUnsure: false
        ))
    }

    public convenience init(feed: AutomationFeed, editing automation: Automation) {
        let form = AutomationForm(automation)
        self.init(feed: feed, draft: AutomationDraft(
            form: form, starting: form, edited: AutomationEdited(automation), isUnsure: false
        ))
    }

    public init(feed: AutomationFeed, draft: AutomationDraft) {
        self.feed = feed
        isCreating = draft.edited == nil
        edited = draft.edited
        starting = draft.starting
        form = draft.form
        isUnsure = draft.isUnsure
        if isCreating && isUnsure { result = .mayExist }
    }

    public var kind: AutomationKind { edited?.kind ?? .schedule }

    public var isChanged: Bool {
        if isCreating { return !form.hasSameValues(as: starting) }
        return !form.changes(from: starting, kind: kind).isEmpty
    }

    func pickOrganization(_ id: String) {
        starting.setOrganization(id)
        form.setOrganization(id)
    }

    public var problems: [AutomationField: AutomationFormProblem] {
        let all = form.problems(kind: kind)
        guard !isCreating else { return all }
        let sent = form.changes(from: starting, kind: kind)
        var fields = Set(sent.keys.compactMap { AutomationField(rawValue: $0) })
        if sent["target_mode"] != nil || fields.contains(.model) || fields.contains(.project)
            || fields.contains(.chat) {
            switch form.mode {
            case .newChat:
                fields.formUnion([.model, .project])
            case .existingChat:
                fields.insert(.chat)
            }
        }
        return all.filter { fields.contains($0.key) }
    }

    public var draft: AutomationDraft? {
        if case .saved = result { return nil }
        return AutomationDraft(form: form, starting: starting, edited: edited, isUnsure: isUnsure)
    }

    public func save() {
        guard !isSaving, isChanged, problems.isEmpty else { return }
        let before = edited
        if let before, feed.changes[before.ref] == .removed {
            result = .gone
            return
        }
        if let before {
            guard feed.begin(before.ref) else {
                result = .notSaved(message: L10n.string("act.running"), detail: nil)
                return
            }
        }
        let snapshot = form
        let sent = before == nil ? snapshot.createBody() : snapshot.changes(from: starting, kind: before?.kind ?? .schedule)
        let wasUnsure = isUnsure
        isSaving = true
        result = nil
        fieldErrors = [:]
        if before == nil { isUnsure = true }
        Task {
            await perform(before, snapshot, sent, wasUnsure)
            if let before { feed.end(before.ref) }
            isSaving = false
        }
    }

    func perform(
        _ before: AutomationEdited?, _ snapshot: AutomationForm,
        _ sent: [String: JSONValue], _ wasUnsure: Bool
    ) async {
        do {
            let answer: Automation
            if let before {
                answer = try await feed.service.edit(before.ref, sent)
            } else {
                answer = try await feed.service.create(snapshot.organizationID, sent)
            }
            if before == nil {
                isUnsure = false
                Task { await feed.refresh() }
            } else {
                feed.replace(answer)
            }
            let missing = apply(snapshot, sent, answer)
            result = .saved(
                answer, missing: missing, isPaused: before?.isEnabled == true && !answer.isEnabled
            )
        } catch {
            guard let error = error as? APIError, let status = error.status,
                  (400...499).contains(status) else {
                result = await uncertain(before, snapshot, sent)
                return
            }
            if before == nil { isUnsure = wasUnsure }
            if status == 403, let before {
                feed.forgetAccess(ownerID: before.ownerID, organizationID: before.organizationID)
            }
            if status == 400 {
                if case .http(_, let response?, _) = error,
                   let validations = response.validations, !validations.isEmpty {
                    if before != nil, sent["enabled"] == nil,
                       validations.contains(where: { $0.field == "enabled" }) {
                        // Servers before coder/coder#33811 change only `enabled`, and ask for it.
                        // Sent along, it would hide that they drop the rest.
                        result = .notSaved(message: L10n.string("form.cannotEdit"), detail: nil)
                        return
                    }
                    validate(validations, message: error.message, before: before, snapshot: snapshot)
                    return
                }
            }
            if let before {
                result = await rejectedEdit(before, error, status: status)
            } else {
                result = status == 404 ? .unavailable : .notSaved(message: error.message, detail: error.detail)
            }
        }
    }

    private func validate(
        _ validations: [ValidationError], message: String?, before: AutomationEdited?,
        snapshot: AutomationForm
    ) {
        let editable = Self.editableFields(snapshot, before: before)
        var mapped: [AutomationField: String] = [:]
        var remaining: [String] = []
        for validation in validations {
            guard let field = AutomationField(rawValue: validation.field) else {
                if !validation.detail.isEmpty { remaining.append(validation.detail) }
                continue
            }
            if editable.contains(field) {
                mapped[field] = validation.detail
            } else if !validation.detail.isEmpty {
                remaining.append(validation.detail)
            }
        }
        fieldErrors = mapped
        if remaining.isEmpty {
            result = nil
            return
        }
        result = .notSaved(message: message, detail: remaining.joined(separator: "\n"))
    }

    private func rejectedEdit(
        _ before: AutomationEdited, _ error: APIError, status: Int
    ) async -> AutomationSaveResult {
        let notSaved = AutomationSaveResult.notSaved(message: error.message, detail: error.detail)
        guard let found = try? await feed.service.find(before.ref) else {
            return status == 404 ? .lost : notSaved
        }
        switch found {
        case .row(let row): feed.replace(row)
        case .deleted: feed.remove(before.ref)
        case .unavailable: break
        }
        guard status == 404 else { return notSaved }
        switch found {
        case .row: return notSaved
        case .deleted: return .gone
        case .unavailable: return .unavailable
        }
    }

    private func uncertain(
        _ before: AutomationEdited?, _ snapshot: AutomationForm, _ sent: [String: JSONValue]
    ) async -> AutomationSaveResult {
        guard let before else {
            isUnsure = true
            Task { await feed.refresh() }
            return .mayExist
        }
        guard let found = try? await feed.service.find(before.ref) else { return .lost }
        switch found {
        case .deleted:
            feed.remove(before.ref)
            return .gone
        case .unavailable:
            return .unavailable
        case .row(let answer):
            feed.replace(answer)
            let missing = apply(snapshot, sent, answer)
            if !missing.isEmpty { return .notYet }
            return .saved(
                answer, missing: missing, isPaused: before.isEnabled && !answer.isEnabled
            )
        }
    }

    private func apply(
        _ snapshot: AutomationForm, _ sent: [String: JSONValue], _ answer: Automation
    ) -> Set<AutomationField> {
        let missing = AutomationForm.missingSettings(sent: sent, answer: answer)
        edited = AutomationEdited(answer)
        starting = AutomationForm(answer)
        form = Self.reconciled(snapshot, sent: sent, answer: answer)
        return missing
    }

    private static func reconciled(
        _ snapshot: AutomationForm, sent: [String: JSONValue], answer: Automation
    ) -> AutomationForm {
        var form = AutomationForm(answer)
        if sent[AutomationField.name.rawValue] != nil { form.name = snapshot.name }
        if sent[AutomationField.prompt.rawValue] != nil { form.prompt = snapshot.prompt }
        if sent[AutomationField.schedule.rawValue] != nil { form.schedule = snapshot.schedule }
        if sent[AutomationField.timeZone.rawValue] != nil { form.timeZone = snapshot.timeZone }
        if sent["target_mode"] != nil {
            form.mode = snapshot.mode
            form.modelID = snapshot.modelID
            form.projectID = snapshot.projectID
            form.chatID = snapshot.chatID
            form.chatTitle = snapshot.chatTitle
        }
        return form
    }

    private static func editableFields(
        _ form: AutomationForm, before: AutomationEdited?
    ) -> Set<AutomationField> {
        guard (before?.kind ?? .schedule) == .schedule else { return [.name, .prompt] }
        var fields: Set<AutomationField> = [.name, .prompt, .schedule, .timeZone]
        if before == nil { fields.insert(.organization) }
        guard form.isTargetKnown else { return fields }
        switch form.mode {
        case .newChat: fields.formUnion([.model, .project])
        case .existingChat: fields.insert(.chat)
        }
        return fields
    }

    private static func changedFields(_ before: AutomationForm, _ after: AutomationForm) -> Set<AutomationField> {
        var changed: Set<AutomationField> = []
        if before.organizationID != after.organizationID { changed.insert(.organization) }
        if before.name != after.name { changed.insert(.name) }
        if before.prompt != after.prompt { changed.insert(.prompt) }
        if before.schedule != after.schedule { changed.insert(.schedule) }
        if before.timeZone != after.timeZone { changed.insert(.timeZone) }
        if before.mode != after.mode || before.modelID != after.modelID { changed.insert(.model) }
        if before.mode != after.mode || before.projectID != after.projectID { changed.insert(.project) }
        if before.mode != after.mode || before.chatID != after.chatID { changed.insert(.chat) }
        return changed
    }
}
