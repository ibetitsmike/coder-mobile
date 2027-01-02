import SwiftUI
import Testing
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
}
