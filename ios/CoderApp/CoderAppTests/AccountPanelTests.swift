import Darwin
import DesignKit
import ProjectsFeature
import QueryCache
import SwiftUI
import Testing
import UIKit
@testable import CoderApp

/// A page over the one below it.
@MainActor
@Observable
private final class PageStack { var path = [1] }

extension DemoShellTests {
/// What VoiceOver reads on a phone while the account panel or Settings covers the tabs.
@MainActor
@Suite("Account panel and Settings over the tabs", .serialized)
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

    /// Its page has neither a navigation bar nor its own button there, as the way back is in the column.
    @Test func voiceOversEscapeLeadsFromAWorkspaceBackToItsChat() async throws {
        _ = try await labels(
            argument: "CoderInitialTab", value: "agents", until: "New chat", layout: .regular, size: CGSize(width: 1000, height: 700)
        ) { window in
            for label in ["Add rate limiting", "Open workspace"] {
                let button = await element(label, in: window)
                #expect(button?.accessibilityActivate() == true, "\(label)")
            }
            let row = await element("Startup logs", in: window)
            #expect(row.map(escapes) == true)
            let pill = await element("Open workspace", in: window)
            #expect(pill != nil)
        }
    }

    @Test func voiceOversEscapeLeadsFromAProjectBackToItsChat() async throws {
        buildAccessibilityTree()
        let pages = PageStack()
        let model = ProjectPageModel(
            projectID: ProjectsHarness.platformID, cache: QueryCache(), service: ProjectsHarness.service(search: .results),
            currentUserID: ProjectsHarness.userID
        )
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NavigationStack(path: Bindable(pages).path) {
            Text(verbatim: "The chat").navigationDestination(for: Int.self) { _ in
                ProjectPageView(model: model, onOpenChat: { _ in }, onNewChat: { _ in }, chatRow: { _, _ in AnyView(EmptyView()) }, onDeleted: {})
            }
        }
        .environment(\.shellLayout, .regular))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let row = await element("skills", in: window)
        #expect(row.map(escapes) == true)
        for _ in 0..<60 where !pages.path.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(pages.path.isEmpty)
    }

    private func element(_ text: String, in window: UIWindow) async -> NSObject? {
        for _ in 0..<60 {
            var seen: Set<ObjectIdentifier> = []
            if let found = find(in: window, seen: &seen, where: { $0.contains(text) }) { return found }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// As VoiceOver asks: the element first, then what contains it.
    private func escapes(from element: NSObject) -> Bool {
        let container = NSSelectorFromString("accessibilityContainer")
        var target: NSObject? = element
        while let current = target {
            if current.accessibilityPerformEscape() { return true }
            let next = current.responds(to: container) ? current.perform(container)?.takeUnretainedValue() as? NSObject : nil
            target = next ?? (current as? UIResponder)?.next
        }
        return false
    }

    @Test func theBarKeepsTouchesFromTheRowsBehindIt() async throws {
        _ = try await labels(argument: "CoderInitialTab", value: "agents", until: "Search chats") { window in
            #expect(reachesTheList(196, 400, in: window))
            guard let bar = tabBar(in: window) else { Issue.record("No tab bar"); return }
            let middle = bar.convert(bar.bounds, to: window).midY
            for x in [60, 120, 180] { #expect(!reachesTheList(CGFloat(x), middle, in: window), "\(x)") }
        }
    }

    /// The list beside the rail keeps its touches down to the edge of the window.
    @Test func theRailLeavesTheRowsBesideItTheirTouches() async throws {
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

    private func tabBar(in view: UIView) -> UITabBar? {
        view as? UITabBar ?? view.subviews.lazy.compactMap(tabBar(in:)).first
    }

    private func reachesTheList(_ x: CGFloat, _ y: CGFloat, in window: UIWindow) -> Bool {
        var view = window.hitTest(CGPoint(x: x, y: y), with: nil)
        while let current = view, !(current is UICollectionView) { view = current.superview }
        return view != nil
    }

    private func labels(argument: String, value: Any, until expected: String,
                        layout: ShellLayout = .compact, size: CGSize = CGSize(width: 393, height: 852), check: (UIWindow) async -> Void = { _ in }) async throws -> [String] {
        buildAccessibilityTree()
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

    private func buildAccessibilityTree() {
        // SwiftUI builds it only for an assistive client; this is the switch XCUITest flips.
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let sym = dlsym(lib, "_AXSSetAutomationEnabled") {
            typealias SetEnabled = @convention(c) (Int32) -> Void
            unsafeBitCast(sym, to: SetEnabled.self)(1)
        }
    }

    private func find(_ label: String, in object: Any, seen: inout Set<ObjectIdentifier>) -> NSObject? {
        find(in: object, seen: &seen) { $0 == label }
    }

    private func find(in object: Any, seen: inout Set<ObjectIdentifier>, where matches: (String) -> Bool) -> NSObject? {
        guard let object = object as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
        if object.isAccessibilityElement { return matches(object.accessibilityLabel ?? "") ? object : nil }
        for child in children(of: object) {
            if let found = find(in: child, seen: &seen, where: matches) { return found }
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
