import Observation
import SwiftUI

/// Decides when the bar of the closed Duo steps aside (DECISIONS O19).
struct BarTuck: Equatable {
    static let travel: CGFloat = 6
    static let topZone: CGFloat = 40
    static let endZone: CGFloat = 20

    private(set) var isTucked = false
    /// Where the last change of `travel` or more ended.
    private var anchor: CGFloat = 0
    private var offset: CGFloat = 0

    /// Offset 0 is the top of the list, and `end` the largest offset it can rest at.
    mutating func scrolled(to newOffset: CGFloat, end: CGFloat, byUser: Bool) {
        offset = min(max(newOffset, 0), max(end, 0))
        if offset <= Self.topZone || offset >= end - Self.endZone {
            isTucked = false
            anchor = offset
        } else if !byUser {
            anchor = offset
        } else if abs(offset - anchor) >= Self.travel {
            isTucked = offset > anchor
            anchor = offset
        }
    }

    mutating func show() {
        isTucked = false
        anchor = offset
    }
}

/// A page that has the bar.
enum BarPage: Hashable {
    case list(BottomBarTab)
    /// An open automation in its own tab.
    case automation

    var hasButton: Bool { self != .automation }
}

struct BarScroll: Equatable {
    var offset: CGFloat = 0
    var end: CGFloat = 0
}

/// The bar of one window and the page whose scrolling moves it. Views observe `isTucked` alone, so
/// a scrolling list draws nothing else again.
@MainActor
@Observable
final class BarTucking {
    private(set) var isTucked = false
    /// False where the bar stays: with VoiceOver, Switch Control or less motion, and on other devices.
    @ObservationIgnored var canTuck = false {
        didSet { if canTuck != oldValue { restart() } }
    }
    /// The tabs keep their lists, and a hidden one can still report.
    @ObservationIgnored var page: BarPage = .list(.chats) {
        didSet {
            if page != oldValue { restart() }
        }
    }
    @ObservationIgnored private var tuck = BarTuck()
    @ObservationIgnored private var scrolls: [BarPage: BarScroll] = [:]
    @ObservationIgnored private var isUserScrolling = false

    func scrolled(_ page: BarPage, to scroll: BarScroll) {
        scrolls[page] = scroll
        guard page == self.page, canTuck else { return }
        tuck.scrolled(to: scroll.offset, end: scroll.end, byUser: isUserScrolling)
        publish()
    }

    func changed(_ page: BarPage, to phase: ScrollPhase) {
        guard page == self.page else { return }
        isUserScrolling = phase == .interacting || phase == .decelerating
    }

    func show() {
        tuck.show()
        publish()
    }

    private func restart() {
        tuck = BarTuck()
        isUserScrolling = false
        let scroll = scrolls[page] ?? BarScroll()
        tuck.scrolled(to: scroll.offset, end: scroll.end, byUser: false)
        publish()
    }

    private func publish() {
        if isTucked != tuck.isTucked { isTucked = tuck.isTucked }
    }
}

extension EnvironmentValues {
    /// Set by the shell for the lists under its bar.
    @Entry var barTucking: BarTucking?
}
