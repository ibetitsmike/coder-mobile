import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation

/// The skill editor: fields, validation, SKILL.md import and save
/// (`SkillEditor.tsx`, the editor views of `SkillsTable.tsx` and
/// `ProjectSkillsDialog.tsx`).
@MainActor
@Observable
public final class SkillEditorModel: Identifiable, DraftForm {
    public enum Mode: Equatable {
        case create
        case edit(String)
        case view(String)
    }

    public enum Field: Hashable { case name, description, body, displayName }

    public struct ImportStatus: Equatable {
        public var isError: Bool
        public var title: String
        public var detail: String
    }

    public nonisolated let id = UUID()
    public let mode: Mode
    /// The list on screen, which a page that is built again replaces.
    var list: SkillsListModel
    var kind: SkillsKind { list.kind }

    public var values: SkillFormValues
    /// The values the editor opened with; nil until an existing skill loads.
    public private(set) var opened: SkillFormValues?
    public private(set) var isLoading = false
    public private(set) var loadError: SkillErrorDisplay?
    public private(set) var isSubmitting = false
    /// Saved or discarded; the sheet closes.
    public private(set) var isDone = false
    public private(set) var submitError: SkillErrorDisplay?
    /// Fields the user changed or that an import filled; errors show for these.
    public private(set) var touched: Set<Field> = []
    public var importText = "" { didSet { if importText != oldValue { importStatus = nil } } }
    public private(set) var importStatus: ImportStatus?

    init(mode: Mode, list: SkillsListModel) {
        self.mode = mode
        self.list = list
        let empty = list.kind.hasProjectSettings ? SkillFormValues.emptyProjectSkill : SkillFormValues(modelInvocable: true)
        values = empty
        opened = mode == .create ? empty : nil
    }

    public var isCreate: Bool { mode == .create }
    public var isReadOnly: Bool { if case .view = mode { true } else { false } }
    public var showsProjectSettings: Bool { kind.hasProjectSettings }

    public var title: String {
        // Organization skills only open read-only here.
        if kind == .organization { return L10n.string("editor.organization.view") }
        let prefix = kind == .personal ? "editor.personal." : "editor.project."
        switch mode {
        case .create: return L10n.string(prefix + "create")
        case .edit: return L10n.string(prefix + "edit")
        case .view: return L10n.string(prefix + "view")
        }
    }

    public var subtitle: String {
        switch kind {
        case .personal: L10n.string("editor.personal.description")
        case .project: L10n.string("editor.project.description")
        case .organization: L10n.string("editor.organization.description")
        }
    }

    public var nameHint: String { L10n.string(kind == .project ? "editor.name.hint.project" : "editor.name.hint.personal") }
    public var bodyPlaceholder: String {
        L10n.string(kind == .project ? "editor.body.placeholder.project" : "editor.body.placeholder.personal")
    }

    public var submitLabel: String {
        if kind == .project { return L10n.string("editor.save") }
        return L10n.string(isCreate ? "editor.createSkill" : "editor.saveSkill")
    }

    // MARK: Validation

    /// The values the web submits: every text trimmed.
    var normalized: SkillFormValues {
        var normalized = values
        normalized.name = values.name.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.description = values.description.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.body = values.body.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.displayName = values.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized
    }

    public var contentSizeBytes: Int { SkillMarkdown.sizeBytes(SkillMarkdown.build(values)) }

    public var sizeMeter: String {
        L10n.format("editor.body.meter", Self.formatKiB(contentSizeBytes), Self.formatKiB(SkillMarkdown.maxSizeBytes))
    }

    public var errors: [Field: String] {
        var errors: [Field: String] = [:]
        let name = values.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            errors[.name] = L10n.string("validation.nameRequired")
        } else if !SkillMarkdown.isValidName(name) {
            errors[.name] = L10n.string("validation.namePattern")
        } else if isCreate, list.existingNames.contains(name.lowercased(with: Locale(identifier: "en_US"))) {
            errors[.name] = L10n.string("validation.nameTaken")
        }
        if !SkillMarkdown.isValidDescription(values.description) {
            errors[.description] = L10n.string("validation.descriptionSize")
        }
        if values.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors[.body] = L10n.string("validation.bodyRequired")
        } else if contentSizeBytes > SkillMarkdown.maxSizeBytes {
            errors[.body] = L10n.format("validation.contentSize", Self.formatKiB(SkillMarkdown.maxSizeBytes))
        }
        if values.action == true, (values.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > 64 {
            errors[.displayName] = L10n.string("validation.displayName")
        }
        return errors
    }

    /// An error to show beside a field.
    public func error(for field: Field) -> String? {
        touched.contains(field) ? errors[field] : nil
    }

    public var isDirty: Bool { opened.map { $0 != values } ?? false }
    /// Closing loses something, also a pasted file that is not imported yet.
    public var isUnsaved: Bool {
        !isReadOnly && (isDirty || !importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    public var keepsDraft: Bool { !isDone && (isUnsaved || isSubmitting) }
    public func discard() { isDone = true }

    public var canSubmit: Bool { !isReadOnly && !isSubmitting && opened != nil && errors.isEmpty && isDirty }

    public func touch(_ field: Field) { touched.insert(field) }

    /// `formatKiB` (`utils/fileSize.ts`).
    static func formatKiB(_ bytes: Int) -> String {
        String(format: "%.1f KiB", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / 1024)
    }

    // MARK: Load

    public func load() async {
        switch mode {
        case .create: return
        case .edit(let name), .view(let name):
            guard opened == nil else { return }
            await load(name)
        }
    }

    private func load(_ name: String) async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let skill = try await list.scope.detail(name)
            do {
                let loaded = try SkillMarkdown.formValues(from: skill)
                opened = loaded
                values = loaded
            } catch {
                loadError = SkillErrorDisplay(message: error.message)
            }
        } catch {
            loadError = .skill(error, fallback: L10n.string("editor.loadFailed"), kind: kind)
        }
    }

    // MARK: Import

    /// "Import": fills the fields from a full SKILL.md. On edit the name
    /// stays, and automatic use changes only when the file sets it.
    public func importMarkdown() {
        let content = importText
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let parsed: SkillFormValues
        do {
            parsed = try SkillMarkdown.parse(content)
        } catch {
            importStatus = ImportStatus(isError: true, title: L10n.string("editor.import.parseFailed"), detail: error.message)
            return
        }
        if isCreate {
            // A file without the setting must not keep an earlier import's.
            values.modelInvocable = true
            values.name = parsed.name
            values.description = parsed.description
            values.body = parsed.body
            if let modelInvocable = parsed.modelInvocable { values.modelInvocable = modelInvocable }
            touched.formUnion([.name, .description, .body])
        } else {
            values.description = parsed.description
            values.body = parsed.body
            if let modelInvocable = parsed.modelInvocable { values.modelInvocable = modelInvocable }
            touched.formUnion([.description, .body])
        }
        importText = ""
        let detailKey = isCreate
            ? "editor.import.done.createInvocable"
            : (parsed.modelInvocable == nil ? "editor.import.done.edit" : "editor.import.done.editInvocable")
        importStatus = ImportStatus(isError: false, title: L10n.string("editor.import.done"), detail: L10n.string(detailKey))
    }

    /// "Upload file": the size check, then the same import as a paste.
    public func importFile(_ data: Data?) {
        importStatus = nil
        guard let data else {
            importStatus = ImportStatus(
                isError: true, title: L10n.string("editor.import.readFailed"), detail: L10n.string("editor.import.readFailed.detail")
            )
            return
        }
        if data.count > SkillMarkdown.maxSizeBytes {
            importStatus = ImportStatus(
                isError: true, title: L10n.string("editor.import.tooLarge"),
                detail: L10n.format("editor.import.tooLarge.detail", Self.formatKiB(SkillMarkdown.maxSizeBytes))
            )
            return
        }
        let content = String(decoding: data, as: UTF8.self)
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            importStatus = ImportStatus(
                isError: true, title: L10n.string("editor.import.empty"), detail: L10n.string("editor.import.empty.detail")
            )
            return
        }
        importText = content
        importMarkdown()
    }

    // MARK: Save

    /// Saves, and closes the editor when it is done.
    @discardableResult
    public func submit() async -> Bool {
        touched.formUnion([.name, .description, .body, .displayName])
        guard canSubmit, let opened else { return false }
        let values = normalized
        let content = SkillMarkdown.build(values)
        isSubmitting = true
        submitError = nil
        defer { isSubmitting = false }
        do {
            switch mode {
            case .create:
                _ = try await list.scope.create(createRequest(values, content: content))
                await list.didSave(created: true)
            case .edit(let name):
                // A settings-only edit keeps the stored SKILL.md as written
                // (`SkillsTable.tsx`, `ProjectSkillsDialog.tsx`).
                let contentChanged = values.name != opened.name
                    || values.description != opened.description.trimmingCharacters(in: .whitespacesAndNewlines)
                    || values.body != opened.body
                let skill = try await list.scope.update(name, updateRequest(values, content: contentChanged ? content : nil))
                list.replace(skill.metadata)
                await list.didSave(created: false)
            case .view:
                return false
            }
            isDone = true
            return true
        } catch {
            if case .edit = mode, (error as? APIError)?.status == 404 {
                await list.editedSkillWasDeleted()
                isDone = true
                return true
            }
            let fallback = L10n.format(isCreate ? "error.create" : "error.save", kind.lowerNoun)
            submitError = .skill(error, fallback: fallback, kind: kind)
            return false
        }
    }

    private func createRequest(_ values: SkillFormValues, content: String) -> CreateSkillRequest {
        guard kind.hasProjectSettings else { return CreateSkillRequest(content: content, modelInvocable: values.modelInvocable) }
        return CreateSkillRequest(
            content: content, action: values.action,
            displayName: values.action == true ? values.displayName : nil,
            modelInvocable: values.modelInvocable
        )
    }

    private func updateRequest(_ values: SkillFormValues, content: String?) -> UpdateSkillRequest {
        guard kind.hasProjectSettings else { return UpdateSkillRequest(content: content, modelInvocable: values.modelInvocable) }
        return UpdateSkillRequest(
            content: content, action: values.action, modelInvocable: values.modelInvocable,
            displayName: values.action == true ? values.displayName : nil
        )
    }
}
