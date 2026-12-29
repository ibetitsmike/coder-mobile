import CoderModels
import Foundation
import Observation

@MainActor
@Observable
public final class AutomationForms {
    @ObservationIgnored private let feed: AutomationFeed
    @ObservationIgnored private let acts: AutomationActs
    @ObservationIgnored private let userID: String

    public private(set) var editor: AutomationEditor?
    public private(set) var choices: AutomationChoices?
    public private(set) var automation: Automation?
    public private(set) var canCreate = false

    public init(feed: AutomationFeed, acts: AutomationActs, userID: String) {
        self.feed = feed
        self.acts = acts
        self.userID = userID
    }

    public func loadCanCreate() async {
        guard !Task.isCancelled else { return }
        do {
            let organizations = try await feed.service.organizations()
            guard !Task.isCancelled else { return }
            let allowed = try await feed.service.canCreate(organizations.map(\.id))
            guard !Task.isCancelled else { return }
            canCreate = organizations.contains { allowed.contains($0.id) }
        } catch {
            return
        }
    }

    public func create(
        timeZone: String = TimeZone.knownTimeZoneIdentifiers.contains(TimeZone.current.identifier)
            ? TimeZone.current.identifier : "UTC"
    ) {
        guard editor == nil else { return }
        let organizationID = feed.organizationID ?? feed.organizations.first?.id ?? ""
        let form = AutomationForm.new(organizationID: organizationID, timeZone: timeZone)
        editor = AutomationEditor(feed: feed, creating: form)
        choices = AutomationChoices(service: feed.service, userID: userID)
        automation = nil
    }

    public func edit(_ automation: Automation) {
        guard editor == nil else { return }
        editor = AutomationEditor(feed: feed, editing: automation)
        choices = AutomationChoices(service: feed.service, userID: userID)
        self.automation = automation
    }

    public func close() {
        guard let editor, !editor.isSaving else { return }
        if let result = editor.result, case .saved(let saved, let missing, let isPaused) = result {
            acts.reportSaved(saved, missing: missing, isPaused: isPaused)
        }
        self.editor = nil
        choices = nil
        automation = nil
    }

    public var draftText: String? {
        guard let editor, editor.isCreating, editor.isUnsure, let draft = editor.draft else {
            return nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(draft) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.count > 100_000 ? nil : text
    }

    public func restore(_ text: String) {
        guard editor == nil else { return }
        let draft = try? JSONDecoder().decode(AutomationDraft.self, from: Data(text.utf8))
        guard let draft, draft.edited == nil, draft.isUnsure else { return }
        editor = AutomationEditor(feed: feed, draft: draft)
        choices = AutomationChoices(service: feed.service, userID: userID)
        automation = nil
    }
}
