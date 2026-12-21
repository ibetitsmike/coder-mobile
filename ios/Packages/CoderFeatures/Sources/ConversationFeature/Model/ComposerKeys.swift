import CoderModels

/// A hardware key the composer reacts to (docs/07 section 10). The software
/// keyboard never produces these: its Return always inserts a newline
/// (docs/10, "Return key").
public enum ComposerKey: Sendable {
    case returnKey
    case escape
    case upArrow
    case downArrow
    /// Only the "/" menu takes Tab (`SkillsTriggerPlugin.tsx:173-184`).
    case tab
}

public struct ComposerKeyModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let shift = ComposerKeyModifiers(rawValue: 1 << 0)
    /// Command or Control, the web's `metaKey || ctrlKey`.
    public static let command = ComposerKeyModifiers(rawValue: 1 << 1)
    public static let option = ComposerKeyModifiers(rawValue: 1 << 2)
}

/// What a key press does. `passThrough` leaves it to the text view, which
/// moves the caret.
enum ComposerKeyAction: Equatable, Sendable {
    case passThrough
    /// The composer inserts the line break: UIKit inserts none for a
    /// Return with Command held.
    case insertNewline
    /// The send key: also promotes the queue head on an empty composer.
    case send
    case sendAfterTurn
    case cancelEdit
    case interrupt
    case cycleOlder
    case cycleNewer
    case restoreCycleDraft
}

/// The composer state a key press depends on.
struct ComposerKeyContext: Equatable, Sendable {
    var sendShortcut: AgentChatSendShortcut
    /// `onSendAfterTurn` is set (`AgentChatInput.tsx:822`).
    var offersSendAfterTurn = false
    var isEditingMessage = false
    var isBusy = false
    var isInterruptPending = false
    var isCycling = false
    /// Editing, read only or a request pending (`AgentChatInput.tsx:883-887`).
    var isCyclingSuppressed = false
    /// No text, attachment or chip.
    var isEmpty = true
    var hasPromptHistory = false
}

extension ComposerKeyAction {
    /// `EnterKeyPlugin` (`ChatMessageInput.tsx:374-424`), `handleEditorKeyDown`
    /// and `handleComposerKeyDown` (`AgentChatInput.tsx:851-945`).
    static func resolve(_ key: ComposerKey, _ modifiers: ComposerKeyModifiers, in context: ComposerKeyContext) -> Self {
        switch key {
        case .returnKey:
            let enterSends = context.sendShortcut != .modifierEnter
            let command = modifiers.contains(.command)
            let shift = modifiers.contains(.shift)
            if context.offersSendAfterTurn, !shift,
               enterSends ? command : modifiers.contains(.option) && !command {
                return .sendAfterTurn
            }
            if shift || (!command && !enterSends) { return .insertNewline }
            return .send
        case .escape:
            if context.isCycling { return .restoreCycleDraft }
            if context.isEditingMessage { return .cancelEdit }
            if context.isBusy, !context.isInterruptPending { return .interrupt }
            return .passThrough
        case .upArrow, .downArrow:
            guard modifiers.isEmpty, !context.isCyclingSuppressed else { return .passThrough }
            if context.isCycling { return key == .upArrow ? .cycleOlder : .cycleNewer }
            guard key == .upArrow, context.isEmpty, context.hasPromptHistory else { return .passThrough }
            return .cycleOlder
        case .tab:
            return .passThrough
        }
    }
}

/// The prompt history cycle (docs/07 section 3.15). `history` is newest
/// first and frozen when the cycle starts.
struct PromptCycle: Equatable, Sendable {
    let history: [String]
    let savedDraft: String
    private(set) var index = 0

    /// Nil when there is no previous prompt.
    init?(history: [String], draft: String) {
        guard !history.isEmpty else { return nil }
        self.history = history
        savedDraft = draft
    }

    var value: String { history[index] }

    mutating func older() {
        index = min(index + 1, history.count - 1)
    }

    /// False when the cycle ends: ArrowDown from the newest restores the
    /// draft.
    mutating func newer() -> Bool {
        guard index > 0 else { return false }
        index -= 1
        return true
    }
}

/// `getAgentChatSendShortcut` (`utils/agentChatSendShortcut.ts:20-33`):
/// until the preference loads, Return must not send, so a saved
/// `modifier_enter` cannot be bypassed.
func effectiveSendShortcut(stored: AgentChatSendShortcut?, isLoading: Bool) -> AgentChatSendShortcut {
    stored ?? (isLoading ? .modifierEnter : .enter)
}

/// Only regular windows swap the web's Command-Return for Shift-Return.
enum ComposerReturnShortcut: Sendable {
    case enter, shiftEnter, commandEnter

    init(preference: AgentChatSendShortcut, regular: Bool) {
        self = preference == .modifierEnter ? (regular ? .shiftEnter : .commandEnter) : .enter
    }

    var sendModifiers: ComposerKeyModifiers {
        switch self {
        case .enter: []
        case .shiftEnter: .shift
        case .commandEnter: .command
        }
    }

    /// Nil inserts a line without invoking a slash command. Preserve the
    /// web's other combinations for queuing after a turn.
    func webModifiers(_ modifiers: ComposerKeyModifiers) -> ComposerKeyModifiers? {
        if modifiers.isEmpty { return self == .enter ? [] : nil }
        if modifiers == .shift { return self == .shiftEnter ? .command : nil }
        return modifiers
    }
}

/// A composer key the system's shortcut list names while Command is held.
struct ComposerShortcut: Equatable, Sendable {
    enum Input: Equatable, Sendable {
        case key(ComposerKey)
        /// Paste and Match Style, the web's Cmd+Shift+V.
        case plainPaste
    }

    var title: String
    var input: Input
    var modifiers: ComposerKeyModifiers

    /// The send and line break keys follow the send shortcut preference;
    /// only the conversation composer recalls prompts.
    static func list(sendShortcut: ComposerReturnShortcut, recallsPrompts: Bool) -> [ComposerShortcut] {
        var shortcuts = [
            ComposerShortcut(title: L10n.string("composer.shortcut.send"), input: .key(.returnKey), modifiers: sendShortcut.sendModifiers),
            ComposerShortcut(title: L10n.string("composer.shortcut.newLine"), input: .key(.returnKey), modifiers: sendShortcut == .enter ? .shift : []),
            ComposerShortcut(title: L10n.string("composer.shortcut.plainPaste"), input: .plainPaste, modifiers: [.command, .option, .shift]),
        ]
        if recallsPrompts {
            shortcuts.append(ComposerShortcut(title: L10n.string("composer.shortcut.previousPrompt"), input: .key(.upArrow), modifiers: []))
        }
        return shortcuts
    }
}
