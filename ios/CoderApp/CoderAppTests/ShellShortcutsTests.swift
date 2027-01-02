import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
struct ShellShortcutsTests {
    @Test func theNumbersFollowTheBarAndOnlyTheCommaOpensSettings() {
        let places = ShellCommandButtons.places
        #expect(places.map(\.key) == ["1", "2", "3", "4", ","])
        #expect(places.map(\.action) == BottomBarTab.allCases.map { .place($0) } + [.settings])
    }

    @Test(arguments: [true, false])
    func onlyAutomationsIsOffWhereTheDeploymentHasNone(offersAutomations: Bool) {
        let shell = ShellActions(offersAutomations: offersAutomations) { _ in }
        #expect(ShellCommandButtons.places.filter { !shell.offers($0.action) }.map(\.key) == (offersAutomations ? [] : ["3"]))
    }

    /// Without this a key would change the place under a form, or do nothing while the user searches.
    @Test(arguments: [true, false])
    func aSheetStopsTheKeysAndAnOpenSearchFieldDoesNot(isSheet: Bool) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        #expect(!window.hasSheet)
        root.present(isSheet ? UIViewController() : UISearchController(searchResultsController: nil), animated: false)
        #expect(root.presentedViewController != nil)
        #expect(window.hasSheet == isSheet)
    }
}
