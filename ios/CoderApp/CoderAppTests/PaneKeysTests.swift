import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
struct PaneKeysTests {
    @Test(arguments: [
        (.ownsKeys, true, true, true, .passesOn),
        (.textField, true, true, true, .endsEditing),
        // In a chat the message field ends typing itself.
        (.textField, true, true, false, .leavesPane),
        (.other, true, true, true, .leavesPane),
        (.other, false, true, true, .closesInspector),
        (.other, false, false, true, .goesBack),
        (.other, false, false, false, .nothing),
    ] as [(EscapeStep.Focus, Bool, Bool, Bool, EscapeStep)])
    func escapeTakesOneStep(focus: EscapeStep.Focus, hasPane: Bool, hasInspector: Bool, canGoBack: Bool, step: EscapeStep) {
        #expect(EscapeStep(focus: focus, hasPane: hasPane, hasInspector: hasInspector, canGoBack: canGoBack) == step)
    }

    @Test func aPanelAtFullSizeLeavesTheChatOutOfTheTabKey() {
        #expect(PaneKeys.panes(hasSidebar: true, hasContent: true, hasInspector: true) == [.sidebar, .content, .inspector])
        #expect(PaneKeys.panes(hasSidebar: true, hasContent: false, hasInspector: true) == [.sidebar, .inspector])
        #expect(PaneKeys.panes(hasSidebar: false, hasContent: false, hasInspector: true) == [.inspector])
    }
}

private final class EscapeKey: UIKey {
    override var keyCode: UIKeyboardHIDUsage { .keyboardEscape }
    override var characters: String { UIKeyCommand.inputEscape }
    override var modifierFlags: UIKeyModifierFlags { [] }
}

private final class EscapePress: UIPress {
    nonisolated(unsafe) var pressed: UIKey?
    override var key: UIKey? { pressed }
}

extension DemoShellTests {
@MainActor
@Suite("Escape over a preview at full size", .serialized)
struct FullPreviewEscapeTests {
    private final class Count { var value = 0 }

    private func content(_ keys: PaneKeys, _ count: Count, title: String = "") -> some View {
        Text(title).modifier(PaneKeyboard(
            keys: keys, hasChat: true, canCompose: true, hidesContent: true,
            hasSidebar: false, hasInspector: true, closeInspector: { count.value += 1 }, goBack: nil
        ))
    }

    @Test(arguments: [true, false])
    func onAPageOverAChatItGoesBackOnlyWhereItMay(mayGoBack: Bool) async throws {
        let keys = PaneKeys(), count = Count()
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Text(verbatim: "").modifier(PaneKeyboard(
            keys: keys, hasChat: false, canCompose: false, hidesContent: false,
            hasSidebar: true, hasInspector: false, closeInspector: {}, goBack: mayGoBack ? { count.value += 1 } : nil
        )))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<20 where receiver(in: host.view)?.isFirstResponder != true { try await Task.sleep(for: .milliseconds(50)) }
        let receiver = try #require(receiver(in: host.view))
        #expect(receiver.isFirstResponder == mayGoBack)
        let press = EscapePress()
        press.pressed = EscapeKey()
        receiver.pressesBegan([press], with: nil)
        #expect(count.value == (mayGoBack ? 1 : 0))
    }

    private func receiver(in view: UIView) -> UIView? {
        if String(describing: type(of: view)) == "Receiver" { return view }
        return view.subviews.lazy.compactMap(receiver).first
    }

    @Test func outsideThePageItLeavesAndInThePageItStays() async throws {
        let keys = PaneKeys(), count = Count()
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: content(keys, count))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<50 where receiver(in: host.view)?.isFirstResponder != true { try await Task.sleep(for: .milliseconds(50)) }
        let receiver = try #require(receiver(in: host.view))
        #expect(receiver.isFirstResponder)
        let press = EscapePress()
        press.pressed = EscapeKey()
        receiver.pressesBegan([press], with: nil)
        #expect(count.value == 1)

        let page = UITextView()
        host.view.addSubview(page)
        #expect(page.becomeFirstResponder())
        host.rootView = content(keys, count, title: "Again")
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.isFirstResponder)
        #expect(count.value == 1)
    }
}
}
