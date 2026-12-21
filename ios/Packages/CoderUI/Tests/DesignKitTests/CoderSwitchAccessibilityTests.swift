import Darwin
@testable import DesignKit
import SwiftUI
import Testing
import UIKit

/// The web-styled switch as VoiceOver meets it: one switch element with its
/// label and on or off value, as the system switch reads.
@Suite("Coder switch accessibility")
@MainActor
struct CoderSwitchAccessibilityTests {
    private struct Element {
        var label: String
        var value: String
        var traits: UIAccessibilityTraits
    }

    private struct Host: View {
        @State var isOn: Bool
        var body: some View {
            Toggle("Require Face ID", isOn: $isOn).toggleStyle(.coderSwitch)
        }
    }

    private func elements(_ view: some View) async throws -> [Element] {
        // SwiftUI builds its accessibility tree only for an assistive
        // client; this is the switch XCUITest flips.
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let sym = dlsym(lib, "_AXSSetAutomationEnabled") {
            typealias SetEnabled = @convention(c) (Int32) -> Void
            unsafeBitCast(sym, to: SetEnabled.self)(1)
        }
        let host = UIHostingController(rootView: view.frame(width: 390))
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var found: [Element] = []
        for _ in 0..<30 {
            host.view.layoutIfNeeded()
            found = walk(host.view)
            if !found.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return found
    }

    private func walk(_ root: UIView) -> [Element] {
        var found: [Element] = []
        func visit(_ object: Any) {
            guard let object = object as? NSObject else { return }
            if object.isAccessibilityElement {
                found.append(Element(
                    label: object.accessibilityLabel ?? "",
                    value: object.accessibilityValue ?? "",
                    traits: object.accessibilityTraits
                ))
                return
            }
            let children = object.accessibilityElements ?? (0..<max(0, object.accessibilityElementCount())).compactMap {
                object.accessibilityElement(at: $0)
            }
            for child in children { visit(child) }
            if let view = object as? UIView, children.isEmpty {
                for subview in view.subviews { visit(subview) }
            }
        }
        visit(root as Any)
        return found
    }

    /// At accessibility sizes too, where the label goes above the track.
    @Test(arguments: [true, false], [DynamicTypeSize.large, .accessibility5])
    func itReadsAsOneSwitchWithItsValue(isOn: Bool, size: DynamicTypeSize) async throws {
        let found = try await elements(Host(isOn: isOn).environment(\.dynamicTypeSize, size))
        let system = try await elements(Toggle("Require Face ID", isOn: .constant(isOn)))
        #expect(found.count == 1)
        #expect(found.first?.label == "Require Face ID")
        #expect(found.first?.value == system.first?.value)
        #expect(found.first?.traits == system.first?.traits)
    }
}

/// Tests run without a scene to give a window.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private func sceneLessWindow(_ frame: CGRect) -> UIWindow {
    UIWindow(frame: frame)
}
