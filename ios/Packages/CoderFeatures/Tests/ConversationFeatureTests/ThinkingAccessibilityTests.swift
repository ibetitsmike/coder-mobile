@testable import ConversationFeature
import SwiftUI
import Testing
import UIKit
import Darwin

/// The disclosure as VoiceOver meets it: one element, with the expanded
/// state, and the capped preview's text reachable after it.
@Suite("Thinking disclosure accessibility (docs/07 section 4.3)")
@MainActor
struct ThinkingAccessibilityTests {
    private struct Element {
        var label: String
        var expanded: UIAccessibility.ExpandedStatus
    }

    private func elements(_ view: some View, until done: ([Element]) -> Bool = { _ in true }) async throws -> [Element] {
        // SwiftUI builds its accessibility tree only for an assistive
        // client; this is the switch XCUITest flips.
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let sym = dlsym(lib, "_AXSSetAutomationEnabled") {
            typealias SetEnabled = @convention(c) (Int32) -> Void
            unsafeBitCast(sym, to: SetEnabled.self)(1)
        }
        let host = UIHostingController(rootView: view.frame(width: 390).fixedSize(horizontal: false, vertical: true))
        // In a window, so a streaming block's reveal runs.
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        var found: [Element] = []
        for _ in 0..<50 {
            host.view.layoutIfNeeded()
            found = walkTree(host.view)
            if done(found) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return found
    }

    private func walkTree(_ root: UIView) -> [Element] {
        var found: [Element] = []
        func walk(_ object: Any) {
            guard let object = object as? NSObject else { return }
            if object.isAccessibilityElement {
                found.append(Element(
                    label: object.accessibilityLabel ?? "",
                    expanded: object.accessibilityExpandedStatus
                ))
                return
            }
            let children = object.accessibilityElements ?? (0..<max(0, object.accessibilityElementCount())).compactMap {
                object.accessibilityElement(at: $0)
            }
            for child in children { walk(child) }
            if let view = object as? UIView, children.isEmpty {
                for subview in view.subviews { walk(subview) }
            }
        }
        walk(root as Any)
        return found
    }

    @Test func theCappedPreviewIsOneExpandedDisclosureThenItsText() async throws {
        let found = try await elements(ThinkingDisclosure(
            text: "**Checking the timing**\n\nThe ticker can fire late on a loaded runner.",
            isStreaming: true, duration: nil, mode: .preview
        )) { $0.contains { $0.label.contains("fire late") } }
        let disclosure = found.filter { $0.label.contains("checking the timing") }
        #expect(disclosure.count == 1)
        #expect(disclosure.first?.expanded == .expanded)
        #expect(found.contains { $0.label.contains("fire late") })
        print("AX preview:", found.map { "[\($0.label) | \($0.expanded.rawValue)]" })
    }

    @Test func aCollapsedBlockSaysSo() async throws {
        let found = try await elements(ThinkingDisclosure(
            text: "**Checking the timing**\n\nThe ticker can fire late on a loaded runner.",
            isStreaming: false, duration: 7, mode: .alwaysCollapsed
        ))
        let disclosure = found.filter { $0.label.contains("checking the timing") }
        #expect(disclosure.count == 1)
        #expect(disclosure.first?.expanded == .collapsed)
        #expect(!found.contains { $0.label.contains("fire late") })
        print("AX collapsed:", found.map { "[\($0.label) | \($0.expanded.rawValue)]" })
    }
}
