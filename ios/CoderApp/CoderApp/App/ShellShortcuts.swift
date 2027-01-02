import DesignKit
import SwiftUI
import UIKit
import WebKit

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
    enum Action: Equatable {
        case newChat, jump, find, place(BottomBarTab), settings, sidebar, inspector
        case previousChat, nextChat, top, latest, back
    }
    var canGoBack = false
    var offersAutomations = false
    let perform: @MainActor (Action) -> Void

    func offers(_ action: Action) -> Bool { action != .place(.automations) || offersAutomations }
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

    /// The numbers follow the order of the bar and stay fixed where a deployment has no automations.
    static let places: [(title: LocalizedStringKey, action: ShellActions.Action, key: KeyEquivalent)] = [
        ("Agents", .place(.chats), "1"),
        ("Projects", .place(.projects), "2"),
        ("Automations", .place(.automations), "3"),
        ("Workspaces", .place(.workspaces), "4"),
        ("Settings", .settings, ","),
    ]

    var body: some View {
        Group {
            command("New chat", .newChat, "n")
            command("Search or jump to", .jump, "k")
            command("Find in sidebar", .find, "f")
            Divider()
            ForEach(Self.places, id: \.key.character) { place in
                command(place.title, place.action, place.key).disabled(shell?.offers(place.action) != true)
            }
            command("Toggle sidebar", .sidebar, "s", [.control, .command])
            command("Toggle inspector", .inspector, "i", [.option, .command])
            Divider()
            command("Back", .back, "[").disabled(shell?.canGoBack != true)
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
    let hasSidebar: Bool
    let hasInspector: Bool
    /// Full size first, then the panel.
    let closeInspector: () -> Void
    /// From a page that Escape may leave.
    let goBack: (() -> Void)?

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
                IdleKeyboard(keys: keys, canCompose: canCompose && !hidesContent, hasChat: hasChat && !hidesContent, isFullSize: hidesContent, closeInspector: hasInspector ? closeInspector : nil, goBack: goBack)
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
                switch EscapeStep(focus: .init(keys.responder), hasPane: keys.pane != nil, hasInspector: hasInspector, canGoBack: goBack != nil) {
                case .passesOn: return .ignored
                case .endsEditing: keys.responder?.resignFirstResponder()
                case .leavesPane: keys.pane = nil
                case .closesInspector: closeInspector()
                case .goesBack: goBack?()
                case .nothing: break
                }
                return .handled
            }
            .onChange(of: hasSidebar) { _, open in
                if !open && keys.pane == .sidebar { keys.pane = nil }
            }
            .onChange(of: hasInspector) { _, open in
                if !open && keys.pane == .inspector { keys.focus(.content) }
            }
            .onChange(of: goBack != nil) { _, canGoBack in
                // The message field of the chat below no longer has the keys.
                if canGoBack && keys.pane != .sidebar { keys.pane = nil }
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

/// What one press of Escape does where neither a dialog nor the message field took it.
enum EscapeStep {
    case passesOn, endsEditing, leavesPane, closesInspector, goesBack, nothing

    enum Focus {
        /// The terminal and a preview's page keep the key.
        case ownsKeys
        case textField, other

        @MainActor
        init(_ responder: UIView?) {
            let isInPage = sequence(first: responder, next: { $0?.superview }).contains { $0 is WKWebView }
            self = if isInPage || responder?.accessibilityIdentifier == PaneInput.terminal { .ownsKeys }
                else if responder is UITextInput { .textField } else { .other }
        }
    }

    init(focus: Focus, hasPane: Bool, hasInspector: Bool, canGoBack: Bool) {
        self = switch focus {
        case .ownsKeys: .passesOn
        case .textField: .endsEditing
        default: hasPane ? .leavesPane : hasInspector ? .closesInspector : canGoBack ? .goesBack : .nothing
        }
    }
}

/// Receives plain keys only when there is no editor or list with focus.
/// A UIKit first responder also receives the first keystroke on iPadOS
/// when Full Keyboard Access is off and SwiftUI has no focused control.
private struct IdleKeyboard: UIViewRepresentable {
    let keys: PaneKeys
    let canCompose: Bool
    let hasChat: Bool
    let isFullSize: Bool
    let closeInspector: (() -> Void)?
    let goBack: (() -> Void)?

    private var takesKeys: Bool { canCompose || isFullSize || goBack != nil }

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
            if key.keyCode == .keyboardEscape, let close = owner.closeInspector ?? owner.goBack {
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
