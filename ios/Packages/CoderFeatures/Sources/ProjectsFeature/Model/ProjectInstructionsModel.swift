import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The instructions editor (`ProjectInstructionsDialog.tsx`, docs/06
/// section 7.6). Rebuilt on every open, unless `ProjectInstructionsDrafts` has one.
@MainActor
@Observable
public final class ProjectInstructionsModel: Identifiable {
    public nonisolated let id = UUID()
    public let project: ChatProject
    /// The saved text the draft started from; moves only when the user
    /// resolves a conflict.
    public private(set) var baseInstructions: String
    public var draft: String { didSet { if draft != oldValue { resetErrors() } } }
    public private(set) var isSaving = false
    public private(set) var isDeleting = false
    /// Saved, deleted or discarded; the page closes.
    public private(set) var isDone = false
    public private(set) var saveError: (any Error)?
    public private(set) var deleteError: (any Error)?

    @ObservationIgnored private let service: ProjectsService
    @ObservationIgnored private let cache: QueryCache

    init(project: ChatProject, service: ProjectsService, cache: QueryCache) {
        self.project = project
        self.service = service
        self.cache = cache
        let saved = cache.data(.chatProjectInstructions(projectID: project.id), as: ChatProjectInstructions.self)?.instructions ?? ""
        baseInstructions = saved
        draft = saved
    }

    /// The saved text in the cache now, which a refetch may have changed.
    public var savedInstructions: String {
        cache.data(.chatProjectInstructions(projectID: project.id), as: ChatProjectInstructions.self)?.instructions ?? ""
    }

    /// Someone else saved while the editor was open (`:85`).
    public var hasConflict: Bool { savedInstructions != baseInstructions }

    public var isEditing: Bool { !baseInstructions.isEmpty }
    public var isBusy: Bool { isSaving || isDeleting }
    public var title: String { L10n.string(isEditing ? "instructions.edit.title" : "instructions.create.title") }

    public var canSave: Bool {
        let normalized = PromptText.sanitize(draft)
        return !normalized.isEmpty && normalized != PromptText.sanitize(baseInstructions) && !hasConflict && !isBusy
    }

    public var asksBeforeLeaving: Bool {
        !isDone && !isBusy && PromptText.sanitize(draft) != PromptText.sanitize(baseInstructions)
    }

    public var canDelete: Bool { isEditing && !isBusy && !hasConflict }

    public var invisibleCharacterCount: Int { PromptText.countInvisibleCharacters(draft) }

    /// The error alert: the server message or the action's fallback, and
    /// the server detail.
    public var errorText: (title: String, detail: String?)? {
        if let saveError { return (errorMessage(saveError, fallback: L10n.string("instructions.saveFailed")), errorDetail(saveError)) }
        if let deleteError { return (errorMessage(deleteError, fallback: L10n.string("instructions.deleteFailed")), errorDetail(deleteError)) }
        return nil
    }

    /// "Keep my draft": the draft will replace the newer text.
    public func keepDraft() {
        baseInstructions = savedInstructions
    }

    /// "Load latest".
    public func loadLatest() {
        baseInstructions = savedInstructions
        draft = savedInstructions
        resetErrors()
    }

    public func discard() {
        isDone = true
    }

    private func resetErrors() {
        saveError = nil
        deleteError = nil
    }

    /// Sends the raw draft (`:112-115`). On success the cache takes the
    /// response, after cancelling a refetch that could land the old text.
    @discardableResult
    public func save() async -> Bool {
        guard canSave else { return false }
        resetErrors()
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await service.updateInstructions(project, draft)
            let key = QueryKey.chatProjectInstructions(projectID: project.id)
            cache.cancel(.key(key))
            cache.setData(key, as: ChatProjectInstructions.self) { _ in saved }
            isDone = true
            return true
        } catch {
            saveError = error
            return false
        }
    }

    /// `DELETE .../instructions`, then an empty cached value (`queries/chatProjects.ts:171-195`).
    @discardableResult
    public func delete() async -> Bool {
        guard canDelete else { return false }
        resetErrors()
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await service.deleteInstructions(project)
            let key = QueryKey.chatProjectInstructions(projectID: project.id)
            cache.cancel(.key(key))
            let projectID = project.id
            cache.setData(key, as: ChatProjectInstructions.self) { _ in
                ChatProjectInstructions(projectID: projectID, instructions: "", updatedBy: nil, updatedAt: nil)
            }
            isDone = true
            return true
        } catch {
            deleteError = error
            return false
        }
    }
}

/// The instructions whose page was replaced before they were saved, such as by another project or when
/// a Duo folds. In memory, as long as the account is signed in.
@MainActor
public final class ProjectInstructionsDrafts {
    private var editors: [String: ProjectInstructionsModel] = [:]

    public init() {}

    func editor(for project: ChatProject, make: () -> ProjectInstructionsModel) -> ProjectInstructionsModel {
        if let kept = editors[project.id], kept.isBusy || kept.asksBeforeLeaving { return kept }
        let editor = make()
        editors[project.id] = editor
        return editor
    }
}
