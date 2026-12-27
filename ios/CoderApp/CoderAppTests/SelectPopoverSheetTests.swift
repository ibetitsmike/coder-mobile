import Foundation
import SwiftUI
import Testing
import UIKit
@testable import CoderApp
@testable import DesignKit

private final class SelectPopoverSheetFinished: @unchecked Sendable {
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
struct SelectPopoverSheetTests {
    @Test("A select list opens in the create workspace sheet")
    func aSelectListOpensInTheCreateWorkspaceSheet() async throws {
        let finished = SelectPopoverSheetFinished()
        // A layout that never ends cannot be failed from the main thread.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 20)
            if !finished.isFinished() {
                fatalError("The main thread hangs: a select list in a sheet")
            }
        }
        SelectPopoverHarness.pending = "open"
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: 852))
        let root = HarnessCreateWorkspace(opensForm: true)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        var found = false
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            var controller = window.rootViewController
            while let presented = controller?.presentedViewController {
                controller = presented
            }
            if let controller,
               controller.presentationController is UIPopoverPresentationController,
               controller.view.frame.width > 100 {
                found = true
                break
            }
        }
        #expect(found)
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
        }
        finished.finish()
        window.isHidden = true
    }
}
