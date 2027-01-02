import CoreGraphics
import DesignKit

/// Where the transcript's scroll view stands, in its own coordinates.
struct TranscriptScrollGeometry: Equatable {
    var offset: CGFloat
    var contentHeight: CGFloat
    var viewportHeight: CGFloat
    /// The adjusted insets: bars, the composer and the keyboard.
    var insetTop: CGFloat
    var insetBottom: CGFloat

    var minOffset: CGFloat { -insetTop }
    var maxOffset: CGFloat { max(minOffset, contentHeight + insetBottom - viewportHeight) }
    /// The top of the area between the bars, in content coordinates.
    var visibleTop: CGFloat { offset + insetTop }
    var visibleHeight: CGFloat { viewportHeight - insetTop - insetBottom }
    var distanceToEnd: CGFloat { maxOffset - offset }
}

enum TranscriptScrollMode: Equatable {
    /// Pinned to the end: every change keeps the last row's bottom edge at
    /// the top of the composer.
    case following
    /// The reader's place: this row's top stays this far below the top of
    /// the visible area through every change.
    case reading(anchorID: String, distanceFromTop: CGFloat)
}

/// What the scroller needs from the collection view, so tests can drive it
/// with a fake.
@MainActor
protocol TranscriptViewport: AnyObject {
    var geometry: TranscriptScrollGeometry { get }
    func setOffset(_ offset: CGFloat, animated: Bool)
    /// Runs layout now, so frames and the content height are real.
    func layoutNow()
    func frame(ofItem id: String) -> CGRect?
    /// Items that have frames, top to bottom.
    func laidOutItems() -> [(id: String, frame: CGRect)]
    /// The transcript's last item, laid out or not.
    var lastItemID: String? { get }
    /// A row of the streaming answer, which grows only at its end.
    func isLiveItem(_ id: String) -> Bool
}

/// The transcript's scroll state and its few actions (the pattern of
/// Signal's `ConversationViewController+Scroll.swift`, written anew).
/// Offsets come from real frames after layout, never from estimates.
@MainActor
final class TranscriptScroller {
    private(set) var mode: TranscriptScrollMode = .following
    weak var viewport: TranscriptViewport?
    /// The anchor row's height when last seen, so a change in it can be
    /// told apart from a change elsewhere.
    private var anchorHeight: (id: String, height: CGFloat)?
    /// The row the reader last expanded or collapsed something in, while
    /// it is still the anchor.
    private var toggledID: String?
    /// A row to reveal once it has grown past this height.
    private var pendingReveal: (id: String, height: CGFloat)?
    /// An animated jump's start is set while the mode already reads at its
    /// end; correcting there would skip the animation.
    private var isHoldingCorrection = false
    /// A long press made while following holds the view; with a text
    /// selection at its end the hold lasts until the reader copies, taps,
    /// or the selection goes (DECISIONS D85).
    private(set) var selectionHold: SelectionHold?

    enum SelectionHold: Equatable {
        /// The finger is down. SwiftUI's text selection takes the touch from
        /// the scroll view, so `isTracking` does not stop following.
        case pressing
        case selected
    }

    /// The end is within this distance counts as reaching it.
    static let endTolerance: CGFloat = 2

    /// The reader moved the content. Only a drag that moves up leaves
    /// following; reaching the end by hand enters it.
    func userDidScroll(from previousOffset: CGFloat, isDragging: Bool) {
        guard let geometry = viewport?.geometry else { return }
        pendingReveal = nil
        selectionHold = nil
        if geometry.distanceToEnd <= Self.endTolerance {
            mode = .following
        } else if case .following = mode {
            if isDragging, geometry.offset < previousOffset - 0.5 { captureAnchor() }
        } else {
            captureAnchor()
        }
    }

    /// The reader scrolled by this much while the frames were ahead of the
    /// offset (a snapshot applied, its correction not yet run).
    func readerMoved(by delta: CGFloat) {
        guard case .reading(let anchorID, let distance) = mode else { return }
        mode = .reading(anchorID: anchorID, distanceFromTop: distance - delta)
    }

    /// The content height, the bounds or the insets changed.
    func layoutDidChange() {
        guard !isHoldingCorrection else { return }
        switch mode {
        case .following:
            pin()
        case .reading(let anchorID, let distance):
            restore(anchorID: anchorID, distance: distance)
            revealIfGrown(anchorID)
        }
    }

    /// The reader expands or collapses a disclosure in this row
    /// (`userLayoutIntent` in `vendor/message-scroller`): following stops,
    /// so the row, and the header tapped in it, stays where it is while it
    /// resizes and while output arrives below. With `revealEnd` (the
    /// working block's expand), a row that grows is then brought into view:
    /// the last row by following the end again, another row by scrolling
    /// its end, or its top when it is too tall, into the visible area.
    func userToggled(_ id: String, revealEnd: Bool) {
        guard let viewport, let frame = viewport.frame(ofItem: id) else { return }
        selectionHold = nil
        mode = .reading(anchorID: id, distanceFromTop: frame.minY - viewport.geometry.visibleTop)
        anchorHeight = nil
        toggledID = id
        pendingReveal = revealEnd ? (id, frame.height) : nil
    }

    /// Repeats layout and correction until the offset holds, so rows that
    /// size themselves on the way are measured before anything shows.
    func settle() {
        guard let viewport else { return }
        for _ in 0..<8 {
            let before = viewport.geometry
            layoutDidChange()
            viewport.layoutNow()
            let after = viewport.geometry
            if abs(after.offset - before.offset) < 0.5, abs(after.contentHeight - before.contentHeight) < 0.5 { return }
        }
    }

    func scroll(_ direction: TranscriptScrollRequest.Direction) {
        guard let viewport else { return }
        let geometry = viewport.geometry
        guard geometry.visibleHeight > 0 else { return }
        let target = switch direction {
        case .top: geometry.minOffset
        case .up: max(geometry.minOffset, geometry.offset - geometry.visibleHeight)
        case .down: min(geometry.maxOffset, geometry.offset + geometry.visibleHeight)
        case .latest: geometry.maxOffset
        }
        if target >= geometry.maxOffset - Self.endTolerance {
            scrollToEnd(animated: false)
            return
        }
        pendingReveal = nil
        selectionHold = nil
        // Lay out the new page before choosing an anchor. Until then, a
        // self-sizing row could restore the position on the previous page.
        isHoldingCorrection = true
        viewport.setOffset(target, animated: false)
        viewport.layoutNow()
        isHoldingCorrection = false
        captureAnchor()
    }

    func scrollToEnd(animated: Bool) {
        mode = .following
        pendingReveal = nil
        selectionHold = nil
        guard let viewport else { return }
        let geometry = viewport.geometry
        guard animated else {
            settle()
            return
        }
        // Lay out the last screen first, so the animation ends on real
        // heights; a long way is covered by a jump.
        if geometry.distanceToEnd > geometry.visibleHeight * 2 {
            viewport.setOffset(geometry.maxOffset - geometry.visibleHeight, animated: false)
            viewport.layoutNow()
        }
        viewport.setOffset(viewport.geometry.maxOffset, animated: true)
    }

    /// A jump to one row (Show in Chat, a bubble's jump actions): its top at
    /// the top of the visible area, then reading from there. Animated from
    /// `start`, only the last screen of the way scrolls, over rows the jump
    /// has just laid out, so it ends on real heights.
    func scrollToItem(_ id: String, animatingFrom start: CGFloat? = nil) {
        guard let viewport, let frame = viewport.frame(ofItem: id) else { return }
        pendingReveal = nil
        selectionHold = nil
        mode = .reading(anchorID: id, distanceFromTop: 0)
        let geometry = viewport.geometry
        let target = min(frame.minY - geometry.insetTop, geometry.maxOffset)
        viewport.setOffset(target, animated: false)
        viewport.layoutNow()
        guard let start, abs(target - start) > 0.5 else {
            captureAnchor()
            return
        }
        let way = min(abs(target - start), geometry.visibleHeight)
        isHoldingCorrection = true
        viewport.setOffset(target < start ? target + way : target - way, animated: false)
        viewport.layoutNow()
        isHoldingCorrection = false
        guard let laidOut = viewport.frame(ofItem: id) else { return }
        let settled = viewport.geometry
        let end = min(laidOut.minY - settled.insetTop, settled.maxOffset)
        mode = .reading(anchorID: id, distanceFromTop: laidOut.minY - settled.insetTop - end)
        anchorHeight = (id, laidOut.height)
        toggledID = nil
        viewport.setOffset(end, animated: true)
    }

    /// Keeps one row's top at the top of the visible area while pages are
    /// prepended below it: the older-messages row while Show in Chat pages
    /// history in.
    func holdAtTop(_ id: String) {
        guard let viewport, let frame = viewport.frame(ofItem: id) else { return }
        selectionHold = nil
        mode = .reading(anchorID: id, distanceFromTop: 0)
        anchorHeight = (id, frame.height)
        viewport.setOffset(frame.minY - viewport.geometry.insetTop, animated: false)
    }

    /// A long press began. While following, the view reads from where it
    /// is, so the text under the finger stays put as output arrives below.
    /// While reading nothing changes.
    func longPressBegan() {
        guard case .following = mode else { return }
        captureAnchor()
        if case .reading = mode { selectionHold = .pressing }
    }

    /// The long press ended. With a text selection the hold stays for the
    /// selection and its menu; without one following resumes.
    func longPressEnded(hasSelection: Bool) {
        guard selectionHold == .pressing else { return }
        if hasSelection {
            selectionHold = .selected
        } else {
            endSelectionHold()
        }
    }

    /// The reader is done with the selection: following resumes, unless
    /// they scrolled away during the hold.
    func endSelectionHold() {
        guard selectionHold != nil else { return }
        selectionHold = nil
        guard case .reading = mode else { return }
        scrollToEnd(animated: true)
    }

    func showsJumpButton(regular: Bool) -> Bool {
        guard case .reading = mode, let geometry = viewport?.geometry else { return false }
        return geometry.distanceToEnd > (regular ? Self.endTolerance : geometry.visibleHeight)
    }

    private func pin() {
        guard let viewport else { return }
        let geometry = viewport.geometry
        if abs(geometry.offset - geometry.maxOffset) > 0.25 {
            viewport.setOffset(geometry.maxOffset, animated: false)
        }
    }

    private func restore(anchorID: String, distance: CGFloat) {
        guard let viewport else { return }
        guard let frame = viewport.frame(ofItem: anchorID) else {
            captureAnchor()
            return
        }
        let geometry = viewport.geometry
        var distance = distance
        if let seen = anchorHeight, seen.id == anchorID, abs(frame.height - seen.height) > 0.25,
           !viewport.isLiveItem(anchorID) {
            // Where a row taller than the screen changed is unknown, so the
            // edge nearer to what is read stays put: keeping a top thousands
            // of points up would move everything visible by the whole change.
            // The streaming answer grows at its end, so its top stays.
            let topAbove = -distance
            let bottomBelow = distance + seen.height - geometry.visibleHeight
            if topAbove > 0, bottomBelow < topAbove {
                distance -= frame.height - seen.height
                mode = .reading(anchorID: anchorID, distanceFromTop: distance)
            }
        }
        anchorHeight = (anchorID, frame.height)
        var target = frame.minY - distance - geometry.insetTop
        if anchorID == toggledID || selectionHold != nil, target > geometry.maxOffset {
            // A collapse near the end, or the keyboard leaving as a held
            // selection takes focus, cannot hold the row; it stays where
            // the end leaves it instead of returning as output arrives.
            // UIKit clamps the offset on its next pass anyway.
            target = geometry.maxOffset
            mode = .reading(anchorID: anchorID, distanceFromTop: frame.minY - target - geometry.insetTop)
        }
        if abs(geometry.offset - target) > 0.25 {
            viewport.setOffset(target, animated: false)
        }
    }

    private func revealIfGrown(_ anchorID: String) {
        guard let pending = pendingReveal, pending.id == anchorID, let viewport,
              let frame = viewport.frame(ofItem: anchorID), abs(frame.height - pending.height) > 0.25 else { return }
        pendingReveal = nil
        guard frame.height > pending.height else { return }
        if anchorID == viewport.lastItemID {
            scrollToEnd(animated: false)
            return
        }
        let geometry = viewport.geometry
        let top = geometry.visibleTop
        guard frame.maxY > top + geometry.visibleHeight, frame.minY > top else { return }
        let distance = frame.height <= geometry.visibleHeight ? geometry.visibleHeight - frame.height : 0
        mode = .reading(anchorID: anchorID, distanceFromTop: distance)
        // At once: the motion of the toggle moves the rows, on one clock with the card.
        viewport.setOffset(frame.minY - distance - geometry.insetTop, animated: false)
    }

    /// The first row whose top is in the visible area, so a row cut off at
    /// the top that grows (a late image) grows upward, out of sight. A row
    /// taller than the visible area anchors itself.
    private func captureAnchor() {
        guard let viewport else { return }
        let geometry = viewport.geometry
        let top = geometry.visibleTop
        let bottom = top + geometry.visibleHeight
        let items = viewport.laidOutItems()
        guard let item = items.first(where: { $0.frame.minY >= top - 0.5 && $0.frame.minY < bottom })
            ?? items.first(where: { $0.frame.maxY > top }) else { return }
        mode = .reading(anchorID: item.id, distanceFromTop: item.frame.minY - top)
        anchorHeight = (item.id, item.frame.height)
        toggledID = nil
    }
}
