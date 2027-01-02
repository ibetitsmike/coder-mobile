import CoderModels
import DesignKit
import SwiftUI
import Testing
import UIKit
@testable import CoderApp

/// Suites that show windows. Some name the demo's tab in the same user default, and a
/// sheet of one closes a menu of another, so they run one after the other.
@Suite(.serialized)
enum DemoShellTests {}

extension DemoShellTests {
/// The account and deployment switcher is on every tab root (DECISIONS O9).
@MainActor
@Suite("Account button on every tab root", .serialized)
struct AccountButtonPlacementTests {
    typealias Tab = SignedInShell.TabID

    @Test(arguments: [Tab.agents, .workspaces, .settings])
    func regularRootDrawsIt(tab: Tab) async throws {
        #expect(try await accountButtonDraws(tab: tab, size: CGSize(width: 1376, height: 1024)))
    }

    /// The demo's real shell in a phone-sized window and in a Duo closed
    /// one, opened on each tab: the root draws the account button.
    @Test(arguments: [Tab.agents, .workspaces, .settings])
    func compactRootDrawsIt(tab: Tab) async throws {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 466, height: 680)] {
            #expect(try await accountButtonDraws(tab: tab, size: size), "\(tab) at \(size)")
        }
    }

    private func accountButtonDraws(tab: Tab, size: CGSize) async throws -> Bool {
        UserDefaults.standard.set(tab.rawValue, forKey: "CoderInitialTab")
        defer { UserDefaults.standard.removeObject(forKey: "CoderInitialTab") }
        StreamPerfSpans.isActive = true
        defer { StreamPerfSpans.isActive = false }
        _ = StreamPerfSpans.drain()
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let root = HarnessDemo()
            .environment(\.shellLayout, size.width >= ShellLayout.minimumRegularWidth ? .regular : .compact)
            .environment(\.windowWidth, size.width)
            .environment(\.windowHeight, size.height)
            .environment(\.isShortCompact, size.height < ShellLayout.shortCompactHeight)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(100))
            if (StreamPerfSpans.drain()["body.AccountButton"]?.mainCount ?? 0) > 0 { return true }
        }
        return false
    }
}
}
