import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation

/// One owner's skill list: loading, the enabled switches, delete, download
/// and export (`SkillsTable.tsx`, `ProjectSkillsDialog.tsx`,
/// `SkillEnabledSwitch.tsx`).
@MainActor
@Observable
public final class SkillsListModel {
    public enum State: Equatable {
        case loading
        case loaded
        case failed(SkillErrorDisplay)
    }

    public let kind: SkillsKind
    public let scope: SkillsScope
    /// Create, edit, enable and delete. Readers see the list and view skills.
    public var canEdit: Bool

    public private(set) var state: State = .loading
    public private(set) var skills: [SkillMetadata] = []
    public private(set) var isRefreshing = false
    /// The pending value of each switch being written.
    public private(set) var pendingEnabled: [String: Bool] = [:]
    public private(set) var downloadingName: String?
    public private(set) var isExporting = false
    public private(set) var deletingName: String?
    public var deleteError: SkillErrorDisplay?
    public var toast: CoderToast?
    public var exported: ExportedFile?

    /// The "Export all" zip's name without the extension.
    let archiveName: String

    /// Weak: the drafts keep the editors, which keep their list.
    @ObservationIgnored private weak var drafts: FormDrafts?
    private let owner: String

    /// `owner` names the list in `drafts`. Without drafts a closed editor loses its input.
    public init(
        kind: SkillsKind, scope: SkillsScope, canEdit: Bool, archiveName: String = "personal-skills",
        drafts: FormDrafts? = nil, owner: String = "personal"
    ) {
        self.drafts = drafts
        self.owner = owner
        self.kind = kind
        self.scope = scope
        self.canEdit = canEdit
        self.archiveName = archiveName
    }

    public var isAtLimit: Bool { skills.count >= SkillMarkdown.maxPerOwner }
    public var canCreate: Bool { canEdit && !isAtLimit && state == .loaded }
    var existingNames: [String] { skills.map { $0.name.lowercased(with: Locale(identifier: "en_US")) } }

    /// Counts for the project page's "Skills" row (`ProjectDetailsPanelView.tsx:98-108`).
    public var disabledCount: Int { skills.filter { !$0.enabled }.count }

    public func load() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let all = try await scope.list()
            // Organization tables list enabled skills only (`enabledOnly`).
            skills = kind == .organization ? all.filter(\.enabled) : all
            state = .loaded
        } catch {
            if skills.isEmpty || state != .loaded {
                let fallback = switch kind {
                case .personal: L10n.string("list.personal.loadFailed")
                case .organization: L10n.string("list.organization.loadFailed")
                case .project: L10n.string("editor.loadFailed")
                }
                state = .failed(.generic(error, fallback: fallback))
            }
        }
    }

    public func isEnabled(_ skill: SkillMetadata) -> Bool {
        pendingEnabled[skill.name] ?? skill.enabled
    }

    /// `PATCH {enabled}`; the switch shows the new value while the write runs.
    public func setEnabled(_ skill: SkillMetadata, _ enabled: Bool) async {
        guard pendingEnabled[skill.name] == nil else { return }
        pendingEnabled[skill.name] = enabled
        defer { pendingEnabled[skill.name] = nil }
        do {
            let updated = try await scope.update(skill.name, UpdateSkillRequest(enabled: enabled))
            replace(updated.metadata)
        } catch {
            let display = SkillErrorDisplay.generic(error, fallback: L10n.format("toast.updateFailed", skill.name))
            toast = CoderToast(style: .error, text: display.message, description: display.detail)
        }
        await load()
    }

    /// Deletes and closes the confirmation on success; a 404 also counts,
    /// as the web removes the detail then.
    public func delete(_ skill: SkillMetadata) async -> Bool {
        deletingName = skill.name
        deleteError = nil
        defer { deletingName = nil }
        do {
            try await scope.remove(skill.name)
            skills.removeAll { $0.name == skill.name }
            toast = CoderToast(style: .success, text: L10n.format("toast.deleted", kind.noun))
            await load()
            return true
        } catch {
            if (error as? APIError)?.status == 404 {
                toast = CoderToast(style: .warning, text: L10n.format("toast.deletedWhileEditing", kind.lowerNoun))
                await load()
                return true
            }
            deleteError = .skill(error, fallback: L10n.format("error.delete", kind.lowerNoun), kind: kind)
            return false
        }
    }

    /// `downloadSkillFile`: the stored SKILL.md as `{name}.md`.
    public func download(_ skill: SkillMetadata) async {
        downloadingName = skill.name
        defer { downloadingName = nil }
        do {
            let detail = try await scope.detail(skill.name)
            exported = try FileExport.file(named: "\(skill.name).md", text: detail.content)
        } catch {
            let display = SkillErrorDisplay.generic(error, fallback: L10n.format("error.download", kind.lowerNoun))
            toast = CoderToast(style: .error, text: display.message, description: display.detail)
        }
    }

    /// "Export all": `{archiveName}.zip` with `{name}/SKILL.md` per skill.
    public func exportAll() async {
        guard !skills.isEmpty else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let scope = scope
            let files = try await withThrowingTaskGroup(of: (String, String).self) { group in
                for skill in skills {
                    group.addTask { (skill.name, try await scope.detail(skill.name).content) }
                }
                var files: [(path: String, text: String)] = []
                for try await (name, content) in group { files.append((path: "\(name)/SKILL.md", text: content)) }
                return files.sorted { $0.path < $1.path }
            }
            exported = try FileExport.zip(named: archiveName, files: files)
        } catch {
            let display = SkillErrorDisplay.generic(error, fallback: L10n.format("error.export", kind.lowerNoun))
            toast = CoderToast(style: .error, text: display.message, description: display.detail)
        }
    }

    /// The editor for a new skill, or nil at the limit.
    public func makeCreateEditor() -> SkillEditorModel? {
        guard canCreate else { return nil }
        return editor(.create, id: "skill/\(owner)")
    }

    /// The editor for an existing skill: edit for editors, view otherwise.
    public func makeEditor(for skill: SkillMetadata) -> SkillEditorModel {
        editor(canEdit ? .edit(skill.name) : .view(skill.name), id: "skill/\(owner)/\(skill.id)/\(canEdit)")
    }

    private func editor(_ mode: SkillEditorModel.Mode, id: String) -> SkillEditorModel {
        guard let drafts else { return SkillEditorModel(mode: mode, list: self) }
        let editor = drafts.form(id) { SkillEditorModel(mode: mode, list: self) }
        editor.list = self
        return editor
    }

    func replace(_ metadata: SkillMetadata) {
        if let index = skills.firstIndex(where: { $0.id == metadata.id }) {
            skills[index] = metadata
        }
    }

    func didSave(created: Bool) async {
        toast = CoderToast(style: .success, text: L10n.format(created ? "toast.created" : "toast.saved", kind.noun))
        await load()
    }

    func editedSkillWasDeleted() async {
        toast = CoderToast(style: .warning, text: L10n.format("toast.deletedWhileEditing", kind.lowerNoun))
        await load()
    }
}
