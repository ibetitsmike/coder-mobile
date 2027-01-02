import DesignKit
import SwiftUI
import UIKit

struct WindowTarget: Hashable, Codable {
    enum Destination: Hashable, Codable { case chat(String), workspace(String) }
    let deployment: String
    let userID: String
    let destination: Destination
}

extension EnvironmentValues {
    @Entry var windowTarget: WindowTarget?
}

struct ShellActions {
    enum Action {
        case newChat, jump, find, agents, workspaces, settings, sidebar, inspector
        case previousChat, nextChat, top, latest
    }
    let perform: @MainActor (Action) -> Void
}

extension FocusedValues {
    @Entry var shellCommands: ShellActions?
}

struct ShellShortcuts: Commands {
    @FocusedValue(\.shellCommands) private var shell

    var body: some Commands {
        CommandMenu("Coder") { ShellCommandButtons(shell: shell) }
    }
}

struct ShellCommandButtons: View {
    let shell: ShellActions?

    var body: some View {
        Group {
            command("New chat", .newChat, "n")
            command("Search or jump to", .jump, "k")
            command("Find in sidebar", .find, "f")
            Divider()
            command("Agents", .agents, "1")
            command("Workspaces", .workspaces, "2")
            command("Settings", .settings, "3")
            command("Open settings", .settings, ",")
            command("Toggle sidebar", .sidebar, "s", [.control, .command])
            command("Toggle inspector", .inspector, "i", [.option, .command])
            Divider()
            command("Next chat", .nextChat, .tab, .control)
            command("Previous chat", .previousChat, .tab, [.control, .shift])
            command("Jump to top", .top, .upArrow)
            command("Jump to latest", .latest, .downArrow)
        }
    }

    private func command(_ title: LocalizedStringKey, _ action: ShellActions.Action, _ key: KeyEquivalent,
                         _ modifiers: EventModifiers = .command) -> some View {
        Button(title) { shell?.perform(action) }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(shell == nil)
    }
}

@MainActor @Observable
final class PaneKeys {
    enum Pane { case sidebar, content, inspector }
    var pane: Pane?
    var find = 0
    var cycle = 0
    var compose = 0
    var inspector = 0
    var keystroke: ComposerKeystroke?
    var scroll: TranscriptScrollRequest?
    weak var window: UIWindow?

    var responder: UIView? {
        let probe = ResponderProbe()
        UIApplication.shared.sendAction(#selector(UIResponder.coderFindResponder(_:)), to: nil, from: probe, for: nil)
        guard probe.view?.window === window else { return nil }
        return probe.view
    }

    /// In the order of the Tab key.
    static func panes(hasSidebar: Bool, hasContent: Bool, hasInspector: Bool) -> [Pane] {
        (hasSidebar ? [.sidebar] : []) + (hasContent ? [.content] : []) + (hasInspector ? [.inspector] : [])
    }

    func focus(_ pane: Pane) {
        self.pane = pane
        if pane == .content { compose += 1 }
    }
}

@MainActor private final class ResponderProbe: NSObject {
    weak var view: UIView?
}

private extension UIResponder {
    @objc func coderFindResponder(_ probe: ResponderProbe) { probe.view = self as? UIView }
}

struct PaneKeyboard: ViewModifier {
    let keys: PaneKeys
    let hasChat: Bool
    let canCompose: Bool
    /// The panel at full size covers the chat, which then takes no keys.
    let hidesContent: Bool
    /// Escape then leaves full size, unless the page has the keyboard.
    var isFullPreview = false
    let hasSidebar: Bool
    let hasInspector: Bool
    let closeInspector: () -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.traversePane, hasSidebar || hasInspector ? TraversePane(movePane) : nil)
            .environment(\.sidebarFocused, keys.pane == .sidebar)
            .environment(\.inspectorFocused, keys.pane == .inspector)
            .environment(\.focusChatComposer, keys.compose)
            .environment(\.composerKeystroke, keys.keystroke)
            .environment(\.transcriptScroll, keys.scroll)
            .environment(\.findInSidebar, keys.find)
            .environment(\.cycleChat, keys.cycle)
            .environment(\.toggleInspector, keys.inspector)
            .background {
                IdleKeyboard(keys: keys, canCompose: canCompose && !hidesContent, hasChat: hasChat && !hidesContent, isFullPreview: isFullPreview, closeInspector: hasInspector ? closeInspector : nil)
                if hasSidebar || hasInspector {
                    ZStack {
                        Button("Next pane") { movePane(step: 1) }.keyboardShortcut(.tab, modifiers: [])
                        Button("Previous pane") { movePane(step: -1) }.keyboardShortcut(.tab, modifiers: .shift)
                    }
                    .opacity(0)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                }
            }
            .onKeyPress(.escape) {
                guard keys.responder?.accessibilityIdentifier != PaneInput.terminal else { return .ignored }
                if keys.pane != nil { keys.pane = nil } else if hasInspector { closeInspector() }
                return .handled
            }
            .onChange(of: hasSidebar) { _, open in
                if !open && keys.pane == .sidebar { keys.pane = nil }
            }
            .onChange(of: hasInspector) { _, open in
                if !open && keys.pane == .inspector { keys.focus(.content) }
            }
    }

    private func movePane(step: Int) {
        let responder = keys.responder
        guard responder?.accessibilityIdentifier != PaneInput.terminal else { return }
        let panes = PaneKeys.panes(hasSidebar: hasSidebar, hasContent: !hidesContent, hasInspector: hasInspector)
        let current = responder?.accessibilityIdentifier == PaneInput.composer ? .content : keys.pane
        let index = current.flatMap { panes.firstIndex(of: $0) } ?? (step > 0 ? -1 : 0)
        responder?.resignFirstResponder()
        keys.focus(panes[(index + step + panes.count) % panes.count])
    }
}

/// Receives plain keys only when there is no editor or list with focus.
/// A UIKit first responder also receives the first keystroke on iPadOS
/// when Full Keyboard Access is off and SwiftUI has no focused control.
private struct IdleKeyboard: UIViewRepresentable {
    let keys: PaneKeys
    let canCompose: Bool
    let hasChat: Bool
    let isFullPreview: Bool
    let closeInspector: (() -> Void)?

    private var takesKeys: Bool { canCompose || isFullPreview }

    func makeUIView(context: Context) -> Receiver { Receiver() }

    func updateUIView(_ view: Receiver, context: Context) {
        view.owner = self
        let idle = keys.pane == nil && takesKeys
        if idle && !view.isFirstResponder { view.focusIfIdle() }
    }

    final class Receiver: UIView {
        var owner: IdleKeyboard?
        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            owner?.keys.window = window
            NotificationCenter.default.addObserver(self, selector: #selector(began), name: UITextView.textDidBeginEditingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(ended), name: UITextView.textDidEndEditingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(ended), name: UITextField.textDidEndEditingNotification, object: nil)
            focusIfIdle()
        }

        @objc private func began(_ note: Notification) {
            guard let view = note.object as? UIView, view.window === window,
                  view.accessibilityIdentifier == PaneInput.composer else { return }
            owner?.keys.pane = .content
        }

        @objc private func ended(_ note: Notification) {
            guard let view = note.object as? UIView, view.window === window else { return }
            if owner?.keys.pane == .content { owner?.keys.pane = nil }
            focusIfIdle()
        }

        func focusIfIdle() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let owner, owner.takesKeys, owner.keys.pane == nil,
                      window?.isKeyWindow == true, window?.rootViewController?.presentedViewController == nil,
                      owner.canCompose ? !(owner.keys.responder is UIKeyInput) : owner.keys.responder == nil else { return }
                becomeFirstResponder()
            }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let owner, owner.keys.pane == nil, owner.takesKeys,
                  let key = presses.first?.key, key.modifierFlags.isDisjoint(with: [.command, .alternate, .control]) else {
                super.pressesBegan(presses, with: event)
                return
            }
            if key.keyCode == .keyboardEscape, let close = owner.closeInspector {
                close()
            } else if !owner.canCompose {
                super.pressesBegan(presses, with: event)
            } else if key.keyCode == .keyboardSpacebar && owner.hasChat {
                owner.keys.scroll = TranscriptScrollRequest(key.modifierFlags.contains(.shift) ? .up : .down)
            } else if key.characters.count == 1, key.characters.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
            }) {
                owner.keys.keystroke = ComposerKeystroke(key.characters)
            } else {
                super.pressesBegan(presses, with: event)
            }
        }
    }
}
