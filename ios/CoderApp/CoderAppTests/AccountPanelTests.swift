import Darwin
import DesignKit
import SwiftUI
import Testing
import UIKit
@testable import CoderApp

extension DemoShellTests {
/// What VoiceOver reads on a phone while the account panel or Settings covers the tabs.
@MainActor
@Suite("Account panel and Settings over the tabs", .serialized, .oneAtATime)
struct AccountPanelTests {
    @Test func panelHidesTheTabs() async throws {
        let labels = try await labels(argument: "CoderOpenAccountPanel", value: true, until: "Help & support")
        #expect(labels.contains("Exit Demo"))
        #expect(labels.contains("Settings"))
        #expect(labels.contains { $0.hasPrefix("Notifications") })
        #expect(!labels.contains("Search chats"))
        #expect(!labels.contains("Projects"))
    }

    @Test func settingsHideTheTabs() async throws {
        let labels = try await labels(argument: "CoderInitialTab", value: "settings", until: "Back")
        #expect(!labels.contains("Search chats"))
        #expect(!labels.contains("Projects"))
    }

    @Test func tabsAreReadWithoutThem() async throws {
        let labels = try await labels(argument: "CoderInitialTab", value: "agents", until: "Search chats")
        #expect(!labels.contains("Help & support"))
        let read = labels.filter { ["Agents", "Projects", "Workspaces", "New chat"].contains($0) }
        // The first is the page's title.
        #expect(read == ["Agents", "New chat", "Agents", "Projects", "Workspaces"], "\(read)")
    }

    @Test(arguments: [(ShellLayout.compact, CGSize(width: 393, height: 852)), (.regular, CGSize(width: 1000, height: 700))])
    func theBadgeLeavesTheDemoAtOnce(layout: ShellLayout, size: CGSize) async throws {
        _ = try await labels(argument: "CoderInitialTab", value: "agents", until: "Exit Demo", layout: layout, size: size) { window in
            var seen: Set<ObjectIdentifier> = []
            let badge = find("Exit Demo", in: window, seen: &seen)
            #expect(badge.map { $0.accessibilityFrame.height >= 44 } == true)
            #expect(badge?.accessibilityActivate() == true)
            var left = false
            for _ in 0..<40 where !left {
                try? await Task.sleep(for: .milliseconds(100))
                seen = []
                left = find("Skip the animation", in: window, seen: &seen) != nil
            }
            #expect(left)
        }
    }

    @Test func theBarKeepsTouchesFromTheRowsBehindIt() async throws {
        _ = try await labels(argument: "CoderInitialTab", value: "agents", until: "Search chats") { window in
            #expect(reachesTheList(196, 400, in: window))
            let bottom = window.bounds.maxY - window.safeAreaInsets.bottom
            #expect(!reachesTheList(196, window.bounds.maxY - 4, in: window))
            #expect(!reachesTheList(8, bottom - 44, in: window))
            #expect(!reachesTheList(385, bottom - 44, in: window))
        }
    }

    /// The list beside the rail keeps its touches down to the edge of the window.
    @Test func theFigureLeavesTheRowsBesideItTheirTouches() async throws {
        let labels = try await labels(
            argument: "CoderInitialTab", value: "agents", until: "Close menu",
            layout: .regular, size: CGSize(width: 1000, height: 420)
        ) { window in
            let bottom = window.bounds.maxY
            #expect(!reachesTheList(45, bottom - 20, in: window))
            for x in [110, 140, 260] { #expect(reachesTheList(CGFloat(x), bottom - 20, in: window), "\(x)") }
        }
        #expect(labels.contains { $0.hasPrefix("Agents") })
        #expect(labels.contains("New chat"))
    }

    private func reachesTheList(_ x: CGFloat, _ y: CGFloat, in window: UIWindow) -> Bool {
        var view = window.hitTest(CGPoint(x: x, y: y), with: nil)
        while let current = view, !(current is UICollectionView) { view = current.superview }
        return view != nil
    }

    private func labels(argument: String, value: Any, until expected: String,
                        layout: ShellLayout = .compact, size: CGSize = CGSize(width: 393, height: 852), check: (UIWindow) async -> Void = { _ in }) async throws -> [String] {
        // SwiftUI builds its accessibility tree only for an assistive
        // client; this is the switch XCUITest flips.
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let sym = dlsym(lib, "_AXSSetAutomationEnabled") {
            typealias SetEnabled = @convention(c) (Int32) -> Void
            unsafeBitCast(sym, to: SetEnabled.self)(1)
        }
        UserDefaults.standard.set(value, forKey: argument)
        defer { UserDefaults.standard.removeObject(forKey: argument) }
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: HarnessDemo()
            .environment(\.shellLayout, layout)
            .environment(\.windowWidth, size.width)
            .environment(\.windowHeight, size.height))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var found: [String] = []
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(100))
            found = []
            var seen: Set<ObjectIdentifier> = []
            read(window, into: &found, seen: &seen)
            if found.contains(expected) {
                await check(window)
                return found
            }
        }
        Issue.record("\(expected) is not among \(found)")
        return found
    }

    private func find(_ label: String, in object: Any, seen: inout Set<ObjectIdentifier>) -> NSObject? {
        guard let object = object as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
        if object.isAccessibilityElement { return object.accessibilityLabel == label ? object : nil }
        for child in children(of: object) {
            if let found = find(label, in: child, seen: &seen) { return found }
        }
        return nil
    }

    private func read(_ object: Any, into found: inout [String], seen: inout Set<ObjectIdentifier>) {
        guard let object = object as? NSObject, !object.accessibilityElementsHidden, seen.insert(ObjectIdentifier(object)).inserted else { return }
        if object.isAccessibilityElement {
            found.append(object.accessibilityLabel ?? "")
            return
        }
        var children = children(of: object)
        if let modal = children.last(where: { ($0 as? NSObject)?.accessibilityViewIsModal == true }) { children = [modal] }
        for child in children { read(child, into: &found, seen: &seen) }
    }

    private func children(of object: NSObject) -> [Any] {
        // A plain view counts `NSNotFound` elements.
        let count = object.accessibilityElementCount()
        let children = object.accessibilityElements
            ?? (count == NSNotFound ? [] : (0..<max(0, count)).compactMap { object.accessibilityElement(at: $0) })
        if children.isEmpty, let view = object as? UIView { return view.subviews.filter { !$0.isHidden } }
        return children
    }
}
}
