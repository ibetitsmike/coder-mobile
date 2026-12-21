import DesignKit
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import ConversationFeature

@MainActor
@Suite("Composer text view")
struct ComposerTextViewTests {
    // The text's own value comes from UIKit's accessibility bundle, which
    // tests do not load, so only the placeholder is checked.
    @Test("VoiceOver reads the placeholder only while the composer is empty")
    func accessibilityValue() {
        let view = ComposerUITextView()
        view.placeholder = "Type a message..."
        #expect(view.accessibilityValue == "Type a message...")
        view.text = "Run the tests"
        #expect(view.accessibilityValue != "Type a message...")
    }

    @Test("Wrapped text then line breaks: every line is laid out in the height the composer asks for")
    func wrappedTextThenLineBreaks() {
        CoderFonts.register()
        let view = ComposerUITextView(fontSize: nil, textInsets: .zero)
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(view)
        // Line heights round to the display's pixels; the 3x iPhone's
        // rounding is the one that left a line unlaid.
        window.traitOverrides.displayScale = 3
        window.isHidden = false
        let width: CGFloat = 338
        // SwiftUI gives the view the height it measures after each change.
        func grow() {
            let height = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            view.layoutIfNeeded()
        }
        grow()
        let sentence = "abc def ghi jak mno par stu bez tez abc def ghi jak mno par stu bez tez abc def ghi jak mno par stu end"
        for piece in [sentence, "\n", "L1", "\n", "L2"] {
            view.insertText(piece)
            grow()
        }
        var lines = 0
        var estimated = 0
        let layout = view.textLayoutManager!
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            if fragment.state == .layoutAvailable { lines += fragment.textLineFragments.count } else { estimated += 1 }
            return true
        }
        #expect(estimated == 0)
        #expect(lines == 5)
        #expect(abs(view.bounds.height - 5 * view.font!.lineHeight) < 2)
    }

    @Test(
        "New chat's prompt scrolls the view around it to a caret the model moves off screen; the conversation composer leaves it",
        arguments: [true, false]
    )
    func caretInEnclosingScrollView(reveals: Bool) async {
        let editor = ComposerTextView(
            text: .constant(""),
            selection: .constant(nil),
            isFocused: .constant(true),
            placeholder: "",
            isDisabled: false,
            accessibilityLabel: "",
            maximumLines: nil,
            revealsCaretInEnclosingScrollView: reveals,
            onKey: { _, _, _ in false }
        )
        let coordinator = editor.makeCoordinator()
        let view = ComposerUITextView(fontSize: nil, textInsets: .zero)
        view.delegate = coordinator
        view.revealsCaretInEnclosingScrollView = editor.revealsCaretInEnclosingScrollView
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 300))
        let scrollView = UIScrollView(frame: window.bounds)
        window.addSubview(scrollView)
        scrollView.addSubview(view)
        window.makeKeyAndVisible()
        view.text = (1...30).map { "Line \($0)" }.joined(separator: "\n")
        let height = view.sizeThatFits(CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
        view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
        scrollView.contentSize = view.frame.size
        scrollView.contentOffset.y = height - scrollView.bounds.height
        #expect(view.becomeFirstResponder())
        func caretIsVisible() -> Bool {
            guard let caret = view.selectedTextRange?.end else { return false }
            // The caret's rect overhangs its line by a point.
            return scrollView.bounds.insetBy(dx: 0, dy: -1).contains(view.convert(view.caretRect(for: caret), to: scrollView))
        }

        // UIKit itself follows a selection change: the caret moves to the
        // start.
        view.selectedRange = NSRange(location: 0, length: 0)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(caretIsVisible())
        let offsetBefore = scrollView.contentOffset.y

        // A caret request from the model moves it back to the end.
        coordinator.sync(view, text: view.text, caretRequest: ComposerCaretRequest(offset: view.text.count))
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(caretIsVisible() == reveals)
        if !reveals { #expect(scrollView.contentOffset.y == offsetBefore) }
    }

    @Test("Disabling a focused prompt waits for the update and respects a completed reload", arguments: [true, false])
    func disableWhileFocused(reenabled: Bool) async throws {
        let coordinator = ComposerTextView(
            text: .constant("Draft"), selection: .constant(nil), isFocused: .constant(true),
            placeholder: "", isDisabled: false, accessibilityLabel: "", onKey: { _, _, _ in false }
        ).makeCoordinator()
        let view = ComposerUITextView()
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 300))
        window.addSubview(view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        coordinator.sync(view, text: "Draft", caretRequest: nil)
        try #require(view.becomeFirstResponder())

        coordinator.parent.isDisabled = true
        coordinator.sync(view, text: "Draft", caretRequest: nil)
        #expect(view.isFirstResponder)
        #expect(view.isEditable)
        if reenabled {
            coordinator.parent.isDisabled = false
            coordinator.sync(view, text: "Draft", caretRequest: nil)
        }
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(view.isEditable == reenabled)
        #expect(view.isFirstResponder == reenabled)
        #expect(view.text == "Draft")
    }

    @Test("The shortcut list names the composer's keys by the send preference")
    func keyCommandsNameTheComposerKeys() {
        let view = ComposerUITextView()
        view.shortcuts = ComposerShortcut.list(sendShortcut: .commandEnter, recallsPrompts: true)
        let commands = view.keyCommands ?? []
        #expect(commands.map(\.title) == ["Send", "New line", "Plain paste", "Previous prompt"])
        #expect(commands.map(\.input) == ["\r", "\r", "v", UIKeyCommand.inputUpArrow])
        #expect(commands.map(\.modifierFlags) == [.command, [], [.command, .alternate, .shift], []])
        let shiftSends = ComposerShortcut.list(sendShortcut: .shiftEnter, recallsPrompts: false)
        #expect(shiftSends.map(\.modifiers) == [.shift, [], [.command, .option, .shift]])
        let enterSends = ComposerShortcut.list(sendShortcut: .enter, recallsPrompts: false)
        #expect(enterSends.map(\.modifiers) == [[], .shift, [.command, .option, .shift]])
    }

    @Test("A copied image is a file; text and links are not")
    func clipboardFiles() {
        let image = NSItemProvider(item: UIImage(systemName: "star")!, typeIdentifier: UTType.png.identifier)
        #expect(ComposerClipboard.isFile(image))
        #expect(ComposerClipboard.mediaType(of: image) == "image/png")
        #expect(!ComposerClipboard.isFile(NSItemProvider(object: "hello" as NSString)))
        #expect(!ComposerClipboard.isFile(NSItemProvider(object: URL(string: "https://coder.com")! as NSURL)))
    }

    @Test("An inline paste tells the keyboard the text changed")
    func inlinePasteNotifiesKeyboard() {
        let view = ComposerUITextView()
        let keyboard = KeyboardSpy()
        view.inputDelegate = keyboard
        let target = ComposerPasteTarget(acceptsFile: { _ in true }, attach: AttachHandler(attach: { _, _, _, _, _, _ in }, attachPreparing: { _, _, _ in }))
        view.apply(ComposerClipboard(paste: ClipboardPaste(text: "short paste"), files: []), to: target)
        #expect(view.text == "short paste")
        #expect(keyboard.events == ["selectionWillChange", "textWillChange", "textDidChange short paste", "selectionDidChange"])
    }

    @Test("Keys that land during an update reach the model and survive the next render; the model's own edits and caret requests apply")
    func keysDuringUpdate() async {
        let model = TextBox()
        let editor = ComposerTextView(
            text: Binding(get: { model.text }, set: { model.text = $0 }),
            selection: .constant(nil),
            isFocused: .constant(false),
            placeholder: "",
            isDisabled: false,
            accessibilityLabel: "",
            onKey: { _, _, _ in false }
        )
        let coordinator = editor.makeCoordinator()
        let view = ComposerUITextView()
        view.delegate = coordinator
        coordinator.sync(view, text: model.text, caretRequest: nil)

        view.insertText("t")
        #expect(model.text == "t")
        // The keyboard delivers held-back keys when an update tells it
        // about a change.
        coordinator.isUpdating = true
        view.insertText("he")
        coordinator.isUpdating = false
        coordinator.sync(view, text: model.text, caretRequest: nil)
        #expect(view.text == "the")
        #expect(view.selectedRange == NSRange(location: 3, length: 0))
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(model.text == "the")

        coordinator.sync(view, text: "", caretRequest: nil)
        #expect(view.text == "")

        let request = ComposerCaretRequest(offset: 2)
        coordinator.sync(view, text: "abcd", caretRequest: request)
        #expect(view.text == "abcd")
        #expect(view.selectedRange == NSRange(location: 2, length: 0))
        view.selectedRange = NSRange(location: 4, length: 0)
        coordinator.sync(view, text: "abcd", caretRequest: request)
        #expect(view.selectedRange == NSRange(location: 4, length: 0))
    }
}

@MainActor
@Suite("Composer caret in characters")
struct ComposerCaretTests {
    @Test("Marked text from an input method and an autocorrect replacement keep the caret and the trigger right")
    func markedTextAndReplacement() throws {
        let model = TextBox()
        let editor = ComposerTextView(
            text: Binding(get: { model.text }, set: { model.text = $0 }),
            selection: Binding(get: { model.selection }, set: { model.selection = $0 }),
            isFocused: .constant(false),
            placeholder: "",
            isDisabled: false,
            accessibilityLabel: "",
            onKey: { _, _, _ in false }
        )
        let coordinator = editor.makeCoordinator()
        let view = ComposerUITextView()
        view.delegate = coordinator
        coordinator.sync(view, text: model.text, caretRequest: nil)

        view.insertText("é👩‍💻 /de")
        #expect(model.selection == 6..<6)
        // Kana composition: the marked text is part of the text until it is
        // committed.
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        #expect(model.text == "é👩‍💻 /deか")
        #expect(model.selection == 7..<7)
        #expect(ComposerModel.slashTrigger(in: model.text, caret: 7)?.query == "deか")
        view.setMarkedText("かn", selectedRange: NSRange(location: 2, length: 0))
        #expect(model.selection == 8..<8)
        view.unmarkText()
        #expect(model.text == "é👩‍💻 /deかn")

        // An autocorrect replacement of the word before the caret.
        // UITextInput offsets count UTF-16: "é👩‍💻 /" is 8.
        let start = try #require(view.position(from: view.beginningOfDocument, offset: 8))
        let range = try #require(view.textRange(from: start, to: view.endOfDocument))
        view.replace(range, withText: "deploy")
        #expect(model.text == "é👩‍💻 /deploy")
        #expect(model.selection == 10..<10)
        let trigger = try #require(ComposerModel.slashTrigger(in: model.text, caret: 10))
        #expect(trigger.slashOffset == 3)
        #expect(trigger.query == "deploy")
    }
}

@MainActor
private final class TextBox {
    var text = ""
    var selection: Range<Int>?
}

/// Tests run without a scene to give a window.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
func sceneLessWindow(_ frame: CGRect) -> UIWindow {
    UIWindow(frame: frame)
}

/// A composer text view bound to a model, rendered the way SwiftUI renders
/// it, with a keyboard that records what it was told.
@MainActor
final class KeyboardedEditor {
    let view = ComposerUITextView()
    let keyboard = KeyboardSpy()
    private let coordinator: ComposerTextView.Coordinator
    private let text: () -> String
    private let caretRequest: () -> ComposerCaretRequest?
    private let undoableEdit: () -> ComposerUndoableEdit?

    init(
        text: Binding<String>,
        caretRequest: @escaping () -> ComposerCaretRequest?,
        undoableEdit: @escaping () -> ComposerUndoableEdit? = { nil },
        onUndoChips: @escaping ([ComposerChip]) -> Void = { _ in }
    ) {
        self.text = { text.wrappedValue }
        self.caretRequest = caretRequest
        self.undoableEdit = undoableEdit
        coordinator = ComposerTextView(
            text: text,
            selection: .constant(nil),
            undoableEdit: nil,
            onUndoChips: onUndoChips,
            isFocused: .constant(false),
            placeholder: "",
            isDisabled: false,
            accessibilityLabel: "",
            onKey: { _, _, _ in false }
        ).makeCoordinator()
        view.delegate = coordinator
        view.inputDelegate = keyboard
        render()
    }

    /// Hands the model's text and caret request to the view, then forgets
    /// what the keyboard heard so far.
    func render() {
        keyboard.events = []
        coordinator.sync(view, text: text(), caretRequest: caretRequest(), undoableEdit: undoableEdit())
    }

    /// The keyboard heard of the latest render's text change, and the view
    /// shows `text`.
    func keyboardSawText(_ text: String) -> Bool {
        view.text == text && keyboard.events.contains("textWillChange") && keyboard.events.contains("textDidChange \(text)")
    }

    /// The keyboard heard of the latest render's caret move, and the caret
    /// is at `offset`.
    func keyboardSawCaret(at offset: Int) -> Bool {
        view.selectedRange == NSRange(location: offset, length: 0)
            && keyboard.events.contains("selectionWillChange") && keyboard.events.contains("selectionDidChange")
    }
}

@MainActor
final class KeyboardSpy: NSObject, UITextInputDelegate {
    var events: [String] = []

    func selectionWillChange(_ textInput: (any UITextInput)?) { events.append("selectionWillChange") }
    func selectionDidChange(_ textInput: (any UITextInput)?) { events.append("selectionDidChange") }
    func textWillChange(_ textInput: (any UITextInput)?) { events.append("textWillChange") }
    func textDidChange(_ textInput: (any UITextInput)?) {
        events.append("textDidChange \((textInput as? UITextView)?.text ?? "")")
    }
    func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}
}
