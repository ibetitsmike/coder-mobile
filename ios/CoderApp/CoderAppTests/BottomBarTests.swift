import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite("Bottom bar")
struct BottomBarTests {
    private func controller(in root: UIViewController) -> UITabBarController? {
        root as? UITabBarController ?? root.children.lazy.compactMap(controller(in:)).first
    }

    @Test(arguments: [(false, true), (true, true), (true, false)])
    func theButtonThatCreatesIsNeverSelected(isShown: Bool, isEnabled: Bool) async throws {
        var created = 0
        let create = isShown ? ShellCreate(title: "New chat", icon: .newChat, isEnabled: isEnabled) { created += 1 } : nil
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: TabView(selection: .constant(BarItem.place(.agents))) {
            PlaceTab(tab: .chats, needsYou: 2) { Color.clear.createsFromBar(create) }
            PlaceTab(tab: .workspaces) { Color.clear.createsFromBar(create) }
            if let create { CreateTab(create: create) }
        }.environment(\.horizontalSizeClass, .compact))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func asks(_ tabs: UITabBarController, _ tab: UITab) -> Bool? { tabs.delegate?.tabBarController?(tabs, shouldSelectTab: tab) }
        var tabs: UITabBarController?
        for _ in 0..<200 {
            tabs = controller(in: host)
            if let tabs, let first = tabs.tabs.first, asks(tabs, first) != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let bar = try #require(tabs)
        #expect(bar.tabs.count == (isShown ? 3 : 2))
        #expect(bar.tabs.first?.badgeValue == "2")
        let last = try #require(bar.tabs.last)
        #expect(asks(bar, last) == !isShown)
        #expect(created == (isShown && isEnabled ? 1 : 0))
        #expect(asks(bar, bar.tabs[0]) == true)
        #expect(created == (isShown && isEnabled ? 1 : 0))
    }

    @Test func theBarStaysAtTheBottomInARegularWindow() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.traitOverrides.horizontalSizeClass = .regular
        let host = UIHostingController(rootView: TabView(selection: .constant(BarItem.place(.agents))) {
            PlaceTab(tab: .chats) { Color.clear }
            PlaceTab(tab: .workspaces) { Color.clear }
        }.bottomTabBar())
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<200 where controller(in: host) == nil { try await Task.sleep(for: .milliseconds(10)) }
        let bar = try #require(controller(in: host))
        #expect(host.traitCollection.horizontalSizeClass == .regular)
        #expect(bar.traitCollection.horizontalSizeClass == .compact)
        #expect(bar.tabBarMinimizeBehavior == .never)
    }

    /// Stands for SwiftUI's delegate.
    private final class Other: NSObject, UITabBarControllerDelegate {
        var selected = 0, asked = 0
        func tabBarController(_ bar: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) { selected += 1 }
        func tabBarController(_ bar: UITabBarController, shouldSelectTab tab: UITab) -> Bool { asked += 1; return false }
    }

    @Test func theOtherDelegateGetsEveryOtherCall() throws {
        let bar = UITabBarController()
        let places = [UITab(title: "Agents", image: nil, identifier: "a") { _ in UIViewController() },
                      UITab(title: "New chat", image: nil, identifier: "c") { _ in UIViewController() }]
        bar.tabs = places
        let first = Other(), second = Other()
        bar.delegate = first
        let delegate = CreateTapDelegate.attached(to: bar)
        #expect(bar.delegate === delegate)
        bar.delegate?.tabBarController?(bar, didSelectTab: places[0], previousTab: nil)
        #expect(bar.delegate?.tabBarController?(bar, shouldSelectTab: places[0]) == false)
        #expect(first.selected == 1 && first.asked == 1)
        let unknown = #selector(UITabBarControllerDelegate.tabBarControllerSupportedInterfaceOrientations(_:))
        #expect(!delegate.responds(to: unknown))

        bar.delegate = second
        #expect(CreateTapDelegate.attached(to: bar) === delegate)
        #expect(CreateTapDelegate.attached(to: bar) === delegate)
        bar.delegate?.tabBarController?(bar, didSelectTab: places[0], previousTab: nil)
        #expect(first.selected == 1 && second.selected == 1)
    }

    @Test func agentsSaysHowManyNeedYou() {
        #expect(BottomBarTab.chats.label(needsYou: 2) == "Agents, 2 needs you")
        #expect(BottomBarTab.chats.label(needsYou: 0) == "Agents")
        #expect(BottomBarTab.projects.label(needsYou: 2) == "Projects")
    }
}
