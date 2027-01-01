import SwiftUI
import Testing
@testable import CoderApp

/// When the bar of the closed Duo steps aside (DECISIONS O19).
@MainActor
@Suite("Bar of the closed Duo")
struct BarTuckTests {
    enum Step {
        case user(CGFloat, Bool)
        case app(CGFloat, Bool)
        case show
    }

    struct Case: CustomTestStringConvertible {
        let testDescription: String
        var end: CGFloat = 500
        let steps: [Step]
    }

    nonisolated static let cases = [
        Case(testDescription: "Down, a little back, and down again", steps: [
            .user(30, false), .user(44, true), .user(90, true), .user(87, true), .user(84, false), .user(88, false), .user(90, true),
        ]),
        Case(testDescription: "The end of a list, with a bounce past it", steps: [
            .user(200, true), .user(479, true), .user(480, false), .user(520, false), .user(476, false), .user(474, false),
            .user(470, false), .user(476, true),
        ]),
        Case(testDescription: "Pull to refresh, then down", steps: [
            .user(-60, false), .user(0, false), .user(40, false), .user(41, false), .user(46, true),
        ]),
        Case(testDescription: "The app scrolls", steps: [.app(300, false), .user(303, false), .user(306, true), .app(0, false)]),
        Case(testDescription: "A tap on the figure", steps: [.user(200, true), .show, .user(205, false), .user(206, true)]),
        Case(testDescription: "A list that hardly scrolls", end: 55, steps: [
            .user(20, false), .user(41, false), .user(55, false), .user(41, false),
        ]),
        Case(testDescription: "Slowly up", steps: [
            .user(100, true), .user(98, true), .user(96, true), .user(95, true), .user(94, false),
        ]),
    ]

    @Test(arguments: cases)
    func theBarFollowsTheUser(_ example: Case) {
        var tuck = BarTuck()
        for (index, step) in example.steps.enumerated() {
            switch step {
            case .user(let offset, let expected):
                tuck.scrolled(to: offset, end: example.end, byUser: true)
                #expect(tuck.isTucked == expected, "step \(index), offset \(offset)")
            case .app(let offset, let expected):
                tuck.scrolled(to: offset, end: example.end, byUser: false)
                #expect(tuck.isTucked == expected, "step \(index), app \(offset)")
            case .show:
                tuck.show()
                #expect(!tuck.isTucked)
            }
        }
    }

    private func tucked() -> BarTucking {
        let bar = BarTucking()
        bar.canTuck = true
        bar.changed(.list(.chats), to: .interacting)
        bar.scrolled(.list(.chats), to: BarScroll(offset: 200, end: 500))
        #expect(bar.isTucked)
        return bar
    }

    @Test func aHiddenListDoesNotMoveIt() {
        let bar = tucked()
        bar.scrolled(.list(.projects), to: BarScroll(offset: 0, end: 500))
        #expect(bar.isTucked)
        bar.changed(.list(.projects), to: .idle)
        bar.scrolled(.list(.chats), to: BarScroll(offset: 190, end: 500))
        #expect(!bar.isTucked)
    }

    @Test func anotherPageShowsItAndMeasuresFromItsOwnPlace() {
        let bar = tucked()
        bar.scrolled(.list(.projects), to: BarScroll(offset: 300, end: 500))
        bar.page = .list(.projects)
        #expect(!bar.isTucked)
        bar.changed(.list(.projects), to: .interacting)
        bar.scrolled(.list(.projects), to: BarScroll(offset: 304, end: 500))
        #expect(!bar.isTucked)
        bar.scrolled(.list(.projects), to: BarScroll(offset: 306, end: 500))
        #expect(bar.isTucked)
    }

    @Test func itStaysWhereItMustNotMove() {
        let bar = tucked()
        bar.canTuck = false
        #expect(!bar.isTucked)
        bar.changed(.list(.chats), to: .interacting)
        bar.scrolled(.list(.chats), to: BarScroll(offset: 300, end: 500))
        #expect(!bar.isTucked)
    }

    @Test func rowsThatArriveDoNotMoveIt() {
        let bar = BarTucking()
        bar.canTuck = true
        bar.scrolled(.list(.chats), to: BarScroll(offset: 200, end: 500))
        bar.changed(.list(.chats), to: .animating)
        bar.scrolled(.list(.chats), to: BarScroll(offset: 300, end: 500))
        #expect(!bar.isTucked)
    }

    @Test func theRoomReachesAboveTheButtonAndTheBar() {
        #expect(ShellBottomBar.tightRoom(withButton: true) == 156)
        #expect(ShellBottomBar.tightRoom(withButton: false) == 96)
    }
}
