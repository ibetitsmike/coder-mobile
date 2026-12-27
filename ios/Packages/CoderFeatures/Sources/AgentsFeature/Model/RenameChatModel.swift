import CoderAPI
import CoderModels
import Foundation
import Observation

/// The "Rename chat" dialog (`RenameChatDialog.tsx`, docs/06 section 5.3).
@MainActor
@Observable
public final class RenameChatModel: Identifiable {
    /// `MaxChatTitleRunes` (`typesGenerated.ts:7209`).
    public static let maxLength = 200
    /// `GENERATED_TITLE_TYPING_CHARACTERS_PER_SECOND` (`RenameChatDialog.tsx:24`).
    static let typingCharactersPerSecond = 80.0

    public let chat: Chat
    public var title: String {
        didSet {
            if title.count > Self.maxLength { title = String(title.prefix(Self.maxLength)) }
        }
    }
    public private(set) var isRenaming = false
    public private(set) var isGenerating = false
    public private(set) var isTyping = false
    public private(set) var generateError: (message: String, detail: String?)?
    /// Bumped when a generated title finished typing, so the view selects it.
    public private(set) var selectAllRequest = 0

    @ObservationIgnored private weak var actions: ChatActionsModel?
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var typingTask: Task<Void, Never>?

    public nonisolated var id: String { chat.id }

    init(chat: Chat, actions: ChatActionsModel) {
        self.chat = chat
        self.actions = actions
        title = chat.title
    }

    public var canSave: Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != chat.title && !isRenaming && !isGenerating && !isTyping && actions?.isOffline() != true
    }

    public var canGenerate: Bool { !isRenaming && !isGenerating && !isTyping && actions?.isOffline() != true }
    public var isInputDisabled: Bool { isRenaming || isGenerating }

    /// The user typed: stop the generated typing and clear its error.
    public func userEdited(_ text: String) {
        if isTyping { cancelTyping() }
        title = text
        generateError = nil
    }

    public func generate() {
        guard let actions, canGenerate else { return }
        let requested = session
        cancelTyping()
        isGenerating = true
        generateError = nil
        let propose = actions.service.proposeTitle
        let chatID = chat.id
        Task {
            do {
                let proposed = try await propose(chatID)
                guard session == requested else { return }
                isGenerating = false
                type(proposed, session: requested)
            } catch {
                guard session == requested else { return }
                generateError = (errorMessage(error, fallback: L10n.string("rename.generateFailed")), errorDetail(error))
                isGenerating = false
            }
        }
    }

    /// Returns true when the dialog should close.
    public func save() async -> Bool {
        guard actions?.isOffline() != true else { return false }
        if isTyping {
            cancelTyping()
            return false
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return close() }
        guard let actions else { return true }
        isRenaming = true
        defer { isRenaming = false }
        do {
            try await actions.mutations.rename(chat.id, title: trimmed)
            return close()
        } catch {
            actions.showError(error, fallback: L10n.string("actions.error.rename"))
            return false
        }
    }

    @discardableResult
    public func close() -> Bool {
        session += 1
        cancelTyping()
        isGenerating = false
        return true
    }

    /// Types the proposed title one grapheme at a time at 80 per second,
    /// then selects it (`RenameChatDialog.tsx:85-131`).
    private func type(_ proposed: String, session requested: Int) {
        let graphemes = Array(proposed)
        title = ""
        isTyping = true
        guard !graphemes.isEmpty else { return finishTyping(proposed, session: requested) }
        let start = ContinuousClock.now
        typingTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.session == requested {
                let elapsed = ContinuousClock.now - start
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                let length = min(graphemes.count, max(1, Int(seconds * Self.typingCharactersPerSecond)))
                self.title = String(graphemes[..<length])
                if length == graphemes.count {
                    self.finishTyping(proposed, session: requested)
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func finishTyping(_ proposed: String, session requested: Int) {
        typingTask = nil
        guard session == requested else { return }
        title = proposed
        isTyping = false
        selectAllRequest += 1
    }

    private func cancelTyping() {
        typingTask?.cancel()
        typingTask = nil
        isTyping = false
    }
}
