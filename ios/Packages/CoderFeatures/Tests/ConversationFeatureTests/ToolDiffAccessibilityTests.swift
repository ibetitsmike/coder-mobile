@testable import ConversationFeature
import DiffKit
import SwiftUI
import Testing
import UIKit
import Darwin

/// Tool card diff rows as VoiceOver reads them: the change kind, then the
/// line number, then the content (docs/09).
@Suite("Tool card diff accessibility")
@MainActor
struct ToolDiffAccessibilityTests {
    private func labels(_ view: some View) async throws -> [String] {
        // SwiftUI builds its accessibility tree only for an assistive
        // client; this is the switch XCUITest flips.
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let sym = dlsym(lib, "_AXSSetAutomationEnabled") {
            typealias SetEnabled = @convention(c) (Int32) -> Void
            unsafeBitCast(sym, to: SetEnabled.self)(1)
        }
        let host = UIHostingController(rootView: view.frame(width: 390).fixedSize(horizontal: false, vertical: true))
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        host.view.layoutIfNeeded()
        var found: [String] = []
        func walk(_ object: Any) {
            guard let object = object as? NSObject else { return }
            if object.isAccessibilityElement {
                found.append(object.accessibilityLabel ?? "")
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
        walk(host.view as Any)
        return found
    }

    @Test func eachRowReadsKindThenNumberThenContent() async throws {
        let diff = parseUnifiedDiff(
            "--- a/x.go\n+++ b/x.go\n@@ -52,2 +52,2 @@\n \ta.Start(ctx)\n-\ttime.Sleep(50)\n+\tclock.Advance(interval)\n"
        ).first
        let found = try await labels(DiffBox(file: ToolFileDiff(path: "x.go", diff: diff)))
        let rows = found.filter { $0.contains(", line ") }
        #expect(rows == [
            "Unchanged, line 52, \ta.Start(ctx)",
            "Removed, line 53, \ttime.Sleep(50)",
            "Added, line 53, \tclock.Advance(interval)",
        ])
    }
}
