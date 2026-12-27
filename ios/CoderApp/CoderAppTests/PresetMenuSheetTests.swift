import Foundation
import SwiftUI
import Testing
import UIKit
@testable import CoderApp
@testable import DesignKit

private final class PresetMenuSheetFinished: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func finish() {
        lock.withLock { value = true }
    }

    func isFinished() -> Bool {
        lock.withLock { value }
    }
}

@MainActor
@Suite(.serialized)
struct PresetMenuSheetTests {
    @Test("A preset menu opens in the create workspace sheet")
    func aPresetMenuOpensInTheCreateWorkspaceSheet() async throws {
        let finished = PresetMenuSheetFinished()
        // A layout that never ends cannot be failed from the main thread.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 20)
            if !finished.isFinished() {
                fatalError("The main thread hangs: a preset menu in a sheet")
            }
        }
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: 852))
        let root = HarnessCreateWorkspace(opensForm: true)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        defer {
            finished.finish()
            window.isHidden = true
        }
        var button: UIButton?
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            var controller = window.rootViewController
            while let presented = controller?.presentedViewController {
                controller = presented
            }
            if let view = controller?.view {
                button = menuButton(in: view, label: "Preset")
                if button != nil { break }
            }
        }
        #expect(button != nil)
        guard let button else { return }
        button.performPrimaryAction()
        var found = false
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            if scene.windows.contains(where: { candidate in
                !candidate.isHidden && candidate.alpha > 0 && containsContextMenu(in: candidate)
            }) {
                found = true
                break
            }
        }
        #expect(found)
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func menuButton(in view: UIView, label: String) -> UIButton? {
        if let button = view as? UIButton,
           (button.menu != nil || button.showsMenuAsPrimaryAction),
           hasLabel(label, in: button) {
            return button
        }
        for subview in view.subviews {
            if let button = menuButton(in: subview, label: label) { return button }
        }
        return nil
    }

    private func hasLabel(_ label: String, in view: UIView) -> Bool {
        var current: UIView? = view
        while let ancestor = current {
            if ancestor.accessibilityLabel == label { return true }
            current = ancestor.superview
        }
        return false
    }

    private func containsContextMenu(in view: UIView) -> Bool {
        if String(describing: type(of: view)).contains("ContextMenu"), isVisible(view) {
            return true
        }
        return view.subviews.contains { containsContextMenu(in: $0) }
    }

    private func isVisible(_ view: UIView) -> Bool {
        if view.window == nil { return false }
        var current: UIView? = view
        while let ancestor = current {
            if ancestor.isHidden || ancestor.alpha <= 0 { return false }
            current = ancestor.superview
        }
        return true
    }
}
