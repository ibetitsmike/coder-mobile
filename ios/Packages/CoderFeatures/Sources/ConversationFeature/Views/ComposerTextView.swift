import CoderModels
import DesignKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Where a composer's paste goes: its attach path, and whether that path
/// takes a file of a media type.
struct ComposerPasteTarget {
    var allowsAttachments = true
    var acceptsFile: (String) -> Bool
    var attach: AttachHandler
}

/// A composer's text editor: a `UITextView`, so the composer decides what a
/// paste does (`PasteSanitizationPlugin`, `ChatMessageInput.tsx:189-338`)
/// instead of the system field pasting text itself.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    /// The user's selection in characters. The view only writes it: the
    /// model moves the caret with `caretRequest`.
    @Binding var selection: Range<Int>?
    var caretRequest: ComposerCaretRequest?
    var undoableEdit: ComposerUndoableEdit?
    /// Undo or redo of an `undoableEdit` sets the chips it changed.
    var onUndoChips: ([ComposerChip]) -> Void = { _ in }
    @Binding var isFocused: Bool
    var placeholder: String
    var isDisabled: Bool
    var accessibilityLabel: String
    var accessibilityHint = ""
    /// The body font's size; Dynamic Type scales it.
    var fontSize: CGFloat?
    var textInsets = UIEdgeInsets.zero
    /// Lines before the text scrolls; nil grows without a limit.
    var maximumLines: Int? = 6
    /// The most the editor may take, at least one line.
    var maximumHeight: CGFloat?
    var minimumHeight: CGFloat = 0
    /// Keeps the caret visible in the scroll view the editor grows inside
    /// (New chat's form).
    var revealsCaretInEnclosingScrollView = false
    var paste: ComposerPasteTarget?
    var sendShortcut: AgentChatSendShortcut = .enter
    var recallsPrompts = false
    /// A hardware key; true when the composer handled it. The closure
    /// inserts a line break at the caret.
    var onKey: (ComposerKey, ComposerKeyModifiers, _ insertLineBreak: () -> Void) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView(fontSize: fontSize, textInsets: textInsets)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: ComposerUITextView, context: Context) {
#if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("composer.update", span) }
#endif
        let coordinator = context.coordinator
        coordinator.parent = self
        let regular = context.environment.shellLayout == .regular
        let shortcut = ComposerReturnShortcut(preference: sendShortcut, regular: regular)
        let traverse = context.environment.traversePane
        view.onKey = { [weak view, onKey] key, modifiers, insertLineBreak in
            if key == .returnKey {
                if let flags = shortcut.webModifiers(modifiers), onKey(key, flags, insertLineBreak) { return true }
                insertLineBreak()
                return true
            }
            if onKey(key, modifiers, insertLineBreak) { return true }
            if key == .tab, let traverse, modifiers.isEmpty || modifiers == .shift {
                traverse(backward: modifiers == .shift)
                return true
            }
            if regular, key == .escape { return view?.resignFirstResponder() == true }
            return false
        }
        view.shortcuts = ComposerShortcut.list(sendShortcut: shortcut, recallsPrompts: recallsPrompts)
        view.accessibilityIdentifier = PaneInput.composer
        view.pasteTarget = isDisabled ? nil : paste
        view.accessibilityLabel = accessibilityLabel
        view.accessibilityHint = accessibilityHint
        view.placeholder = placeholder
        view.revealsCaretInEnclosingScrollView = revealsCaretInEnclosingScrollView

        coordinator.sync(view, text: text, caretRequest: caretRequest, undoableEdit: undoableEdit)
        let focus = context.environment.focusChatComposer
        let keystroke = context.environment.composerKeystroke
        let requested = coordinator.lastFocus.map { $0 != focus } ?? false
        let typed = coordinator.lastFocus != nil && coordinator.lastKeystroke != keystroke ? keystroke?.text : nil
        coordinator.lastFocus = focus
        coordinator.lastKeystroke = keystroke
        if regular, !isDisabled, requested || typed != nil {
            DispatchQueue.main.async { [weak view] in
                guard let view, view.isEditable, view.window?.isKeyWindow == true, view.becomeFirstResponder() else { return }
                if let typed { view.changeOutsideKeyboard { view.insertText(typed) } }
            }
        } else if isFocused, !view.isFirstResponder, !isDisabled {
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { _ = view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerUITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
#if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("composer.sizeThatFits", span) }
#endif
        let line = (view.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineLimit = maximumLines.map { ceil(line * CGFloat($0)) } ?? .greatestFiniteMagnitude
        let maximum = max(min(lineLimit, maximumHeight ?? .greatestFiniteMagnitude), ceil(line))
        let height = min(max(fitted, ceil(line), minimumHeight), maximum)
        let scrolls = fitted > maximum
        view.scrolls = scrolls
        if view.isScrollEnabled != scrolls {
            DispatchQueue.main.async {
                // A later size in the same pass can have decided otherwise.
                let scrolls = view.scrolls
                guard view.isScrollEnabled != scrolls else { return }
                view.isScrollEnabled = scrolls
                // Text that arrives in one piece (a paste, a recalled
                // prompt) grew the view while it could not scroll, so the
                // caret is still below the visible lines.
                if scrolls { view.scrollRangeToVisible(view.selectedRange) }
            }
        }
        return CGSize(width: width, height: height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        /// Set while `sync` writes the view, whose delegate calls must not
        /// write state back during the update.
        var isUpdating = false
        /// The text the view and the model last agreed on.
        var syncedText: String?
        var lastFocus: Int?
        var lastKeystroke: ComposerKeystroke?
        var appliedCaretRequest: ComposerCaretRequest?
        var appliedUndoableEdit: UUID?

        init(_ parent: ComposerTextView) { self.parent = parent }

        /// Writes the model's own changes to the view. A render can carry a
        /// text from before the latest keystrokes, so only a text that
        /// differs from the last agreed one is written, and a caret request
        /// is applied once.
        func sync(_ view: ComposerUITextView, text: String, caretRequest: ComposerCaretRequest?, undoableEdit: ComposerUndoableEdit? = nil) {
            if parent.isDisabled, view.isFirstResponder {
                // Disabling a focused UITextView resigns it synchronously. During
                // an organization switch that re-enters SwiftUI's responder graph.
                DispatchQueue.main.async { [weak self, weak view] in
                    guard self?.parent.isDisabled == true else { return }
                    view?.isEditable = false
                }
            } else {
                view.isEditable = !parent.isDisabled
            }
            isUpdating = true
            defer { isUpdating = false }
            // Marked text (IME, keyboard dictation) belongs to the text view
            // until it is committed.
            guard view.markedTextRange == nil else { return }
            var wrote = false
            let edit = undoableEdit.flatMap { $0.id == appliedUndoableEdit ? nil : $0 }
            appliedUndoableEdit = undoableEdit?.id
            if text != syncedText {
                syncedText = text
                if view.text != text {
                    if let edit, view.text == edit.textBefore { apply(edit, to: view) }
                    if view.text != text { view.changeOutsideKeyboard { view.text = text } }
                    wrote = true
                }
            }
            if let caretRequest, caretRequest != appliedCaretRequest {
                appliedCaretRequest = caretRequest
                let caret = text.index(text.startIndex, offsetBy: min(caretRequest.offset, text.count))
                view.changeOutsideKeyboard { view.selectedRange = NSRange(caret..<caret, in: text) }
                wrote = true
            }
            if wrote {
                publishFromView(view)
                view.revealCaretSoon()
            }
        }

        /// Replaces the text through the text view, so its undo stack keeps
        /// the change, and puts the chips in the same undo group.
        private func apply(_ edit: ComposerUndoableEdit, to view: ComposerUITextView) {
            let text = edit.textBefore
            guard let lower = text.index(text.startIndex, offsetBy: edit.range.lowerBound, limitedBy: text.endIndex),
                  let upper = text.index(text.startIndex, offsetBy: edit.range.upperBound, limitedBy: text.endIndex) else { return }
            let range = NSRange(lower..<upper, in: text)
            guard let start = view.position(from: view.beginningOfDocument, offset: range.location),
                  let end = view.position(from: start, offset: range.length),
                  let textRange = view.textRange(from: start, to: end) else { return }
            let undoManager = view.undoManager
            undoManager?.beginUndoGrouping()
            view.changeOutsideKeyboard { view.replace(textRange, withText: edit.replacement) }
            if let undoManager, edit.chipsBefore != edit.chipsAfter {
                registerChips(edit.chipsBefore, undoing: edit.chipsAfter, on: undoManager)
            }
            undoManager?.endUndoGrouping()
        }

        private func registerChips(_ chips: [ComposerChip], undoing current: [ComposerChip], on undoManager: UndoManager) {
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.parent.onUndoChips(chips)
                coordinator.registerChips(current, undoing: chips, on: undoManager)
            }
        }

        func textViewDidChange(_ view: UITextView) {
#if DEBUG
            let span = StreamPerfSpans.begin()
            defer { StreamPerfSpans.end("composer.didChange", span) }
#endif
            (view as? ComposerUITextView)?.revealCaretSoon()
            // The keyboard can deliver keys it held back while the update
            // tells it about a change; they still belong to the model.
            guard !isUpdating else { return publishFromView(view) }
            let text = view.nativeText
            syncedText = text
            parent.text = text
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            (view as? ComposerUITextView)?.revealCaretSoon()
            guard !isUpdating else { return publishFromView(view) }
            setSelection(of: view)
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }

        /// Hands the view's text and selection to the model once the
        /// update is over.
        func publishFromView(_ view: UITextView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                let text = view.nativeText
                self.syncedText = text
                if self.parent.text != text { self.parent.text = text }
                self.setSelection(of: view)
            }
        }

        private func setSelection(of view: UITextView) {
#if DEBUG
            let span = StreamPerfSpans.begin()
            defer { StreamPerfSpans.end("composer.selection", span) }
#endif
            let text = view.nativeText
            guard let range = Range(view.selectedRange, in: text) else { return }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let selection = start..<(start + text[range].count)
            if parent.selection != selection { parent.selection = selection }
        }
    }
}

extension UITextView {
    /// The text as a native Swift string. `text` wraps the view's NSString,
    /// and every compare, count and index on such a string takes Swift's
    /// slow bridged path: a third of a keystroke's time in a long draft.
    var nativeText: String {
        var text = text ?? ""
        text.makeContiguousUTF8()
        return text
    }
}

final class ComposerUITextView: UITextView {
    var onKey: ((ComposerKey, ComposerKeyModifiers, _ insertLineBreak: () -> Void) -> Bool)?
    var pasteTarget: ComposerPasteTarget?
    var placeholder = ""
    var shortcuts: [ComposerShortcut] = []
    /// Keys the composer handled on press, so their release is not passed
    /// on either.
    private var handledKeys: Set<UIKeyboardHIDUsage> = []

    /// What `isScrollEnabled` becomes after the layout pass.
    var scrolls = false

    static func bodyFont(size: CGFloat? = nil) -> UIFont {
        let spec = CoderTextStyle.body.spec
        let size = size ?? spec.size
        let base = UIFont(name: spec.face.name, size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
    }

    /// The body font, or `fontSize` scaled by Dynamic Type.
    convenience init(fontSize: CGFloat?, textInsets: UIEdgeInsets) {
        self.init()
        font = Self.bodyFont(size: fontSize)
        adjustsFontForContentSizeCategory = true
        backgroundColor = .clear
        textContainerInset = textInsets
        textContainer.lineFragmentPadding = 0
        textContainer.heightTracksTextView = false
        isScrollEnabled = false
        textColor = UIColor(CoderColor.contentPrimary)
        tintColor = UIColor(CoderColor.contentLink)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        // The scroll view's own reveal for the rising keyboard leaves the
        // caret's line on the edge, under the bar below.
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidShow), name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    @objc private func keyboardDidShow() {
        revealCaretSoon()
    }

    // UIKit sizes the text container to the view while it cannot scroll, and
    // to the measured size while measuring. TextKit 2 estimates a paragraph
    // it has not laid out yet at the font's line height, which can end a
    // fraction of a point below the measured height; such a paragraph is
    // never laid out, so after wrapped text the newest line stayed hidden
    // until the next growth. The view's own height still clips the text.
    override func layoutSubviews() {
#if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("composer.layoutSubviews", span) }
#endif
        super.layoutSubviews()
        unboundContainerHeight()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitted = super.sizeThatFits(size)
        unboundContainerHeight()
        return fitted
    }

    private func unboundContainerHeight() {
        if textContainer.size.height < Self.unlimitedHeight { textContainer.size.height = Self.unlimitedHeight }
    }

    private static let unlimitedHeight: CGFloat = 10_000_000

    // MARK: Caret

    var revealsCaretInEnclosingScrollView = false
    private var isRevealPending = false

    /// Shows the caret in the scroll view around a view that grows instead
    /// of scrolling (New chat's form). That scroll view does not follow a
    /// caret moved by a key (Cmd+Up) or by the model. Waits a turn, so the
    /// model has the change, and lays out so the view has its new height.
    func revealCaretSoon() {
        guard revealsCaretInEnclosingScrollView, !isRevealPending else { return }
        isRevealPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isRevealPending = false
            revealCaret()
        }
    }

    private func revealCaret() {
        guard !isScrollEnabled, isFirstResponder, let caret = selectedTextRange?.end else { return }
        var ancestor = superview
        while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
        guard let scrollView = ancestor as? UIScrollView else { return }
        window?.layoutIfNeeded()
        let rect = convert(caretRect(for: caret), to: scrollView).insetBy(dx: 0, dy: -Self.caretMargin)
        scrollView.scrollRectToVisible(rect, animated: false)
    }

    private static let caretMargin: CGFloat = 8

    // MARK: Keys

    /// Names the composer's keys in the list the system shows while Command
    /// is held. The text view's own handling of these keys comes before key
    /// commands, so a press still reaches `pressesBegan`.
    override var keyCommands: [UIKeyCommand]? {
        shortcuts.enumerated().map { index, shortcut in
            let flags = UIKeyModifierFlags(shortcut.modifiers)
            switch shortcut.input {
            case .key(let key):
                return UIKeyCommand(
                    title: shortcut.title, action: #selector(runShortcut(_:)), input: key.keyCommandInput,
                    modifierFlags: flags, propertyList: index
                )
            case .plainPaste:
                return UIKeyCommand(title: shortcut.title, action: #selector(pasteAndMatchStyle(_:)), input: "v", modifierFlags: flags)
            }
        }
    }

    @objc private func runShortcut(_ command: UIKeyCommand) {
        guard markedTextRange == nil, let index = command.propertyList as? Int, shortcuts.indices.contains(index),
              case .key(let key) = shortcuts[index].input else { return }
        _ = onKey?(key, shortcuts[index].modifiers, insertLineBreak)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            // While text is marked the keys belong to the input method: Return
            // commits the composition (Lexical skips its key commands while
            // composing, `Lexical.dev.js:2866`).
            guard let key = press.key, let composerKey = ComposerKey(key.keyCode), markedTextRange == nil,
                  onKey?(composerKey, ComposerKeyModifiers(key.modifierFlags), insertLineBreak) == true else {
                unhandled.insert(press)
                continue
            }
            handledKeys.insert(key.keyCode)
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { !isHandled($0) }
        if !unhandled.isEmpty { super.pressesChanged(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = releaseHandled(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = releaseHandled(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func insertLineBreak() {
        changeOutsideKeyboard { insertText("\n") }
    }

    private func isHandled(_ press: UIPress) -> Bool {
        guard let code = press.key?.keyCode else { return false }
        return handledKeys.contains(code)
    }

    /// Forgets the handled presses and returns the rest, which UIKit saw
    /// begin and so must also see end.
    private func releaseHandled(_ presses: Set<UIPress>) -> Set<UIPress> {
        presses.filter { press in
            guard let code = press.key?.keyCode, handledKeys.remove(code) != nil else { return true }
            return false
        }
    }

    /// Makes a change that did not come from the keyboard and tells the
    /// keyboard, which otherwise keeps the text and caret it last read: its
    /// autocapitalization, autocorrection and predictions go stale (a word
    /// typed after a pasted one came out capitalized).
    func changeOutsideKeyboard(_ change: () -> Void) {
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.textWillChange(self)
        change()
        inputDelegate?.textDidChange(self)
        inputDelegate?.selectionDidChange(self)
    }

    // MARK: Paste

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) {
            // `numberOfItems` and `hasStrings` do not read the clipboard, so
            // they never show the paste prompt.
            guard isEditable, pasteTarget != nil else { return super.canPerformAction(action, withSender: sender) }
            return UIPasteboard.general.numberOfItems > 0
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        guard let pasteTarget else { return super.paste(sender) }
        apply(ComposerClipboard.read(.general, isPlainText: false), to: pasteTarget)
    }

    /// Paste and Match Style (Cmd+Option+Shift+V): the web's Cmd+Shift+V,
    /// which always pastes text inline. A key command of the app's own
    /// cannot read the clipboard; this system one can.
    override func pasteAndMatchStyle(_ sender: Any?) {
        guard let pasteTarget else { return super.pasteAndMatchStyle(sender) }
        apply(ComposerClipboard.read(.general, isPlainText: true), to: pasteTarget)
    }

    func apply(_ clipboard: ComposerClipboard, to target: ComposerPasteTarget) {
        let route = routePaste(clipboard.paste, allowsAttachments: target.allowsAttachments, acceptsFile: target.acceptsFile)
        if route.attachesFiles {
            let providers = clipboard.files
            Task {
                for provider in providers {
                    await loadPastedFile(provider)?.hand(to: target.attach)
                }
            }
        }
        switch route.text {
        case .inline(let text):
            changeOutsideKeyboard { insertText(text) }
        case .file(let name, let text):
            handAttachment(Data(text.utf8), name: name, mediaType: "text/plain", to: target.attach)
        case nil:
            break
        }
    }

    // MARK: Accessibility

    /// The placeholder while empty, as a text field reads it.
    override var accessibilityValue: String? {
        get { (text ?? "").isEmpty ? placeholder : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }
}

/// The clipboard at the moment of a paste.
struct ComposerClipboard {
    var paste: ClipboardPaste
    /// Items without a text form: images and copied files.
    var files: [NSItemProvider]

    /// Reads the clipboard. Only call this from a paste the user asked for,
    /// or the system asks for permission.
    @MainActor
    static func read(_ board: UIPasteboard, isPlainText: Bool) -> ComposerClipboard {
        let files = board.itemProviders.filter(isFile)
        return ComposerClipboard(
            paste: ClipboardPaste(
                fileMediaTypes: files.map { mediaType(of: $0) },
                text: board.hasStrings ? board.string : nil,
                isPlainText: isPlainText
            ),
            files: files
        )
    }

    /// Rich text, links and plain text all carry a text type; an image or a
    /// copied file has only data types (a file may add its file URL).
    static func isFile(_ provider: NSItemProvider) -> Bool {
        let types = provider.registeredContentTypes
        return !types.contains { $0.conforms(to: .text) } && types.contains { !$0.conforms(to: .url) }
    }

    /// The media type of its first type that is not a URL.
    static func mediaType(of provider: NSItemProvider) -> String {
        provider.registeredContentTypes.first { !$0.conforms(to: .url) }?.preferredMIMEType ?? ""
    }
}

extension ComposerKey {
    init?(_ code: UIKeyboardHIDUsage) {
        switch code {
        case .keyboardReturnOrEnter, .keypadEnter: self = .returnKey
        case .keyboardEscape: self = .escape
        case .keyboardUpArrow: self = .upArrow
        case .keyboardDownArrow: self = .downArrow
        case .keyboardTab: self = .tab
        default: return nil
        }
    }

    var keyCommandInput: String {
        switch self {
        case .returnKey: "\r"
        case .escape: UIKeyCommand.inputEscape
        case .upArrow: UIKeyCommand.inputUpArrow
        case .downArrow: UIKeyCommand.inputDownArrow
        case .tab: "\t"
        }
    }
}

extension UIKeyModifierFlags {
    init(_ modifiers: ComposerKeyModifiers) {
        self = []
        if modifiers.contains(.shift) { insert(.shift) }
        if modifiers.contains(.command) { insert(.command) }
        if modifiers.contains(.option) { insert(.alternate) }
    }
}

extension ComposerKeyModifiers {
    init(_ flags: UIKeyModifierFlags) {
        self = []
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) || flags.contains(.control) { insert(.command) }
        if flags.contains(.alternate) { insert(.option) }
    }
}
