import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// Screen 18, "General" (docs/06 section 9.1, docs/10 screen 18). Each
/// control writes only its own preference field, then refetches
/// (`queries/users.ts:425-439`).
@MainActor
@Observable
public final class GeneralSettingsModel {
    public enum Field: Hashable, Sendable, CaseIterable {
        case thinkingDisplay, shellDisplay, codeDiffDisplay, collapseSteps, sendShortcut
    }

    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    public var toast: CoderToast?
    /// Values sent and not yet confirmed, so a control shows what was chosen.
    public private(set) var pending = UpdateUserPreferenceSettingsRequest()
    public private(set) var saving: Set<Field> = []
    @ObservationIgnored private var generations: [Field: Int] = [:]

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        queries.observe(QueryDefinition(key: .preferenceSettings, fetch: service.preferences))
        queries.observe(QueryDefinition(key: .chatUserCustomPrompt, fetch: service.customPrompt))
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    // MARK: Preferences

    public var saved: UserPreferenceSettings? { cache.data(.preferenceSettings, as: UserPreferenceSettings.self) }
    public var preferencesState: QueryState { cache.state(.preferenceSettings) }
    public var preferencesError: (any Error)? { saved == nil ? preferencesState.error : nil }

    public func retryPreferences() { cache.invalidate(.key(.preferenceSettings)) }

    public var thinkingDisplay: ThinkingDisplayMode { pending.thinkingDisplayMode ?? saved?.thinkingDisplayMode ?? .auto }
    public var shellDisplay: AgentDisplayMode { pending.shellToolDisplayMode ?? saved?.shellToolDisplayMode ?? .auto }
    public var codeDiffDisplay: AgentDisplayMode { pending.codeDiffDisplayMode ?? saved?.codeDiffDisplayMode ?? .auto }
    /// Newer servers always collapse steps and have no such setting.
    public var offersCollapseSteps: Bool { saved?.collapseAssistantSteps != nil }
    public var collapseSteps: Bool { pending.collapseAssistantSteps ?? saved?.collapseAssistantSteps ?? false }
    public var requiresModifierToSend: Bool {
        (pending.agentChatSendShortcut ?? saved?.agentChatSendShortcut ?? .enter) == .modifierEnter
    }

    /// The shortcut switch is disabled while loading or saving
    /// (`ChatSendShortcutSettings.tsx:18-53`); the others only need data.
    public func isDisabled(_ field: Field) -> Bool {
        if saved == nil { return true }
        return field == .sendShortcut && saving.contains(.sendShortcut)
    }

    public func setThinkingDisplay(_ value: ThinkingDisplayMode) {
        save(.thinkingDisplay, UpdateUserPreferenceSettingsRequest(thinkingDisplayMode: value))
    }

    public func setShellDisplay(_ value: AgentDisplayMode) {
        save(.shellDisplay, UpdateUserPreferenceSettingsRequest(shellToolDisplayMode: value))
    }

    public func setCodeDiffDisplay(_ value: AgentDisplayMode) {
        save(.codeDiffDisplay, UpdateUserPreferenceSettingsRequest(codeDiffDisplayMode: value))
    }

    public func setCollapseSteps(_ value: Bool) {
        save(.collapseSteps, UpdateUserPreferenceSettingsRequest(collapseAssistantSteps: value))
    }

    public func setRequiresModifierToSend(_ value: Bool) {
        save(.sendShortcut, UpdateUserPreferenceSettingsRequest(agentChatSendShortcut: value ? .modifierEnter : .enter))
    }

    private func save(_ field: Field, _ request: UpdateUserPreferenceSettingsRequest) {
        pending.merge(request)
        saving.insert(field)
        let generation = (generations[field] ?? 0) + 1
        generations[field] = generation
        let update = service.updatePreferences
        Task {
            do {
                let response = try await update(request)
                cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in response }
                cache.invalidate(.key(.preferenceSettings))
            } catch {
                toast = CoderToast(style: .error, text: Self.failureMessage(field))
            }
            // A newer choice for the same control is still in flight.
            guard generations[field] == generation else { return }
            pending.clear(field)
            saving.remove(field)
        }
    }

    static func failureMessage(_ field: Field) -> String {
        switch field {
        case .thinkingDisplay: L10n.string("general.thinking.failed")
        case .shellDisplay: L10n.string("general.shell.failed")
        case .codeDiffDisplay: L10n.string("general.codeDiff.failed")
        case .collapseSteps: L10n.string("general.collapse.failed")
        case .sendShortcut: L10n.string("general.shortcut.failed")
        }
    }

    // MARK: Personal instructions

    public var customPrompt: String? { cache.data(.chatUserCustomPrompt, as: UserChatCustomPrompt.self)?.customPrompt }
    public var customPromptState: QueryState { cache.state(.chatUserCustomPrompt) }

    public func retryCustomPrompt() { cache.invalidate(.key(.chatUserCustomPrompt)) }

    public func makeInstructionsEditor() -> PersonalInstructionsModel? {
        guard let customPrompt else { return nil }
        return PersonalInstructionsModel(saved: customPrompt, cache: cache, service: service)
    }
}

/// The pushed editor for "Personal instructions"
/// (`PersonalInstructionsSettings.tsx:51-146`).
@MainActor
@Observable
public final class PersonalInstructionsModel: Identifiable, Hashable {
    public nonisolated let id = UUID()
    public private(set) var saved: String
    public var draft: String
    public private(set) var isSaving = false
    public private(set) var saveFailed = false
    public private(set) var showsSaved = false
    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    @ObservationIgnored private var savedIndicatorTask: Task<Void, Never>?

    init(saved: String, cache: QueryCache, service: AgentSettingsService) {
        self.saved = saved
        self.draft = saved
        self.cache = cache
        self.service = service
    }

    /// Clear and Save show once the text differs from the saved value.
    public var isDirty: Bool { draft != saved }
    public var canClear: Bool { !isSaving && !draft.isEmpty }
    public var canSave: Bool { !isSaving && isDirty }
    public var invisibleCharacterCount: Int { PromptText.countInvisibleCharacters(draft) }

    public func clear() { draft = "" }

    public func save() async {
        guard canSave else { return }
        isSaving = true
        saveFailed = false
        do {
            let response = try await service.updateCustomPrompt(draft)
            cache.setData(.chatUserCustomPrompt, as: UserChatCustomPrompt.self) { _ in response }
            cache.invalidate(.key(.chatUserCustomPrompt))
            saved = response.customPrompt
            draft = response.customPrompt
            showSavedIndicator()
        } catch {
            saveFailed = true
        }
        isSaving = false
    }

    /// `useTemporarySavedState`: 2.5 s.
    private func showSavedIndicator() {
        showsSaved = true
        savedIndicatorTask?.cancel()
        savedIndicatorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.showsSaved = false
        }
    }

    public nonisolated static func == (lhs: PersonalInstructionsModel, rhs: PersonalInstructionsModel) -> Bool { lhs.id == rhs.id }
    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension UpdateUserPreferenceSettingsRequest {
    mutating func merge(_ other: UpdateUserPreferenceSettingsRequest) {
        if let value = other.thinkingDisplayMode { thinkingDisplayMode = value }
        if let value = other.shellToolDisplayMode { shellToolDisplayMode = value }
        if let value = other.codeDiffDisplayMode { codeDiffDisplayMode = value }
        if let value = other.collapseAssistantSteps { collapseAssistantSteps = value }
        if let value = other.agentChatSendShortcut { agentChatSendShortcut = value }
    }

    mutating func clear(_ field: GeneralSettingsModel.Field) {
        switch field {
        case .thinkingDisplay: thinkingDisplayMode = nil
        case .shellDisplay: shellToolDisplayMode = nil
        case .codeDiffDisplay: codeDiffDisplayMode = nil
        case .collapseSteps: collapseAssistantSteps = nil
        case .sendShortcut: agentChatSendShortcut = nil
        }
    }
}
