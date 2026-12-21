import CoreGraphics
import DesignKit
import Testing
@testable import ConversationFeature

/// A column of rows with known heights, laid out like the collection view:
/// 8 points above and below, 14 between rows, every row laid out.
@MainActor
private final class FakeViewport: TranscriptViewport {
    var rows: [(id: String, height: CGFloat)]
    var offset: CGFloat = 0
    var viewportHeight: CGFloat = 800
    var insetTop: CGFloat = 100
    var insetBottom: CGFloat = 140

    init(rows: [(id: String, height: CGFloat)]) { self.rows = rows }

    var frames: [(id: String, frame: CGRect)] {
        var y: CGFloat = 8
        return rows.map { row in
            defer { y += row.height + 14 }
            return (row.id, CGRect(x: 0, y: y, width: 390, height: row.height))
        }
    }

    var geometry: TranscriptScrollGeometry {
        let contentHeight = (frames.last?.frame.maxY ?? 0) + 8
        return TranscriptScrollGeometry(
            offset: offset, contentHeight: contentHeight, viewportHeight: viewportHeight,
            insetTop: insetTop, insetBottom: insetBottom
        )
    }

    /// Every offset set, and whether it animated.
    var offsets: [(offset: CGFloat, animated: Bool)] = []

    func setOffset(_ offset: CGFloat, animated: Bool) {
        self.offset = offset
        offsets.append((offset, animated))
    }
    func layoutNow() {}
    func frame(ofItem id: String) -> CGRect? { frames.first { $0.id == id }?.frame }
    func laidOutItems() -> [(id: String, frame: CGRect)] { frames }
    var lastItemID: String? { rows.last?.id }
    var liveID: String?
    func isLiveItem(_ id: String) -> Bool { id == liveID }

    /// The distance from the top of the visible area to a row's top.
    func distanceFromTop(_ id: String) -> CGFloat? {
        frame(ofItem: id).map { $0.minY - geometry.visibleTop }
    }
}

@MainActor
@Suite("Transcript scroll state")
struct TranscriptScrollerTests {
    private func makeScroller(rowCount: Int = 20) -> (TranscriptScroller, FakeViewport) {
        let viewport = FakeViewport(rows: (0..<rowCount).map { ("row-\($0)", 200) })
        let scroller = TranscriptScroller()
        scroller.viewport = viewport
        scroller.settle()
        return (scroller, viewport)
    }

    @Test("Opening pins the last row's bottom to the top of the composer")
    func opensAtEnd() {
        let (scroller, viewport) = makeScroller()
        #expect(scroller.mode == .following)
        #expect(viewport.offset == viewport.geometry.maxOffset)
        let lastBottom = viewport.frame(ofItem: "row-19")!.maxY + 8
        #expect(lastBottom - viewport.offset == viewport.viewportHeight - viewport.insetBottom)
    }

    @Test("A short thread sits at the top")
    func shortThread() {
        let (scroller, viewport) = makeScroller(rowCount: 2)
        #expect(scroller.mode == .following)
        #expect(viewport.offset == -viewport.insetTop)
    }

    @Test("Keyboard paging uses the space between the bars and holds the page as output arrives")
    func keyboardPaging() {
        let (scroller, viewport) = makeScroller()
        let end = viewport.offset
        scroller.scroll(.up)
        #expect(viewport.offset == end - 560)
        viewport.rows.append(("new", 100))
        scroller.layoutDidChange()
        #expect(viewport.offset == end - 560)
        scroller.scroll(.down)
        #expect(viewport.offset == end)
        scroller.scroll(.down)
        #expect(viewport.offset == viewport.geometry.maxOffset)
        #expect(scroller.mode == .following)
        scroller.scroll(.top)
        #expect(viewport.offset == -viewport.insetTop)
        scroller.scroll(.latest)
        #expect(viewport.offset == viewport.geometry.maxOffset)
        #expect(!scroller.showsJumpButton(regular: true))
    }

    @Test("A drag up leaves following and anchors the top row")
    func dragUpReads() {
        let (scroller, viewport) = makeScroller()
        let previous = viewport.offset
        viewport.offset -= 300
        scroller.userDidScroll(from: previous, isDragging: true)
        guard case .reading(let anchorID, let distance) = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        #expect(viewport.distanceFromTop(anchorID) == distance)
        #expect(!scroller.showsJumpButton(regular: false))
        #expect(scroller.showsJumpButton(regular: true))
    }

    @Test("Moving up without a drag, like a programmatic scroll or a fling's end, keeps following")
    func nonDragKeepsFollowing() {
        let (scroller, viewport) = makeScroller()
        let previous = viewport.offset
        viewport.offset -= 300
        scroller.userDidScroll(from: previous, isDragging: false)
        #expect(scroller.mode == .following)
    }

    @Test("Reaching the end by hand enters following")
    func reachEnd() {
        let (scroller, viewport) = makeScroller()
        viewport.offset -= 2_000
        scroller.userDidScroll(from: viewport.offset + 2_000, isDragging: true)
        #expect(scroller.mode != .following)
        #expect(scroller.showsJumpButton(regular: false))
        let previous = viewport.offset
        viewport.offset = viewport.geometry.maxOffset - 1
        scroller.userDidScroll(from: previous, isDragging: true)
        #expect(scroller.mode == .following)
    }

    @Test("The down button returns to the end and follows")
    func downButton() {
        let (scroller, viewport) = makeScroller()
        viewport.offset -= 2_000
        scroller.userDidScroll(from: viewport.offset + 2_000, isDragging: true)
        scroller.scrollToEnd(animated: false)
        #expect(scroller.mode == .following)
        #expect(viewport.offset == viewport.geometry.maxOffset)
    }

    @Test("New content while following stays pinned to the end")
    func applyWhileFollowing() {
        let (scroller, viewport) = makeScroller()
        viewport.rows.append(("row-20", 500))
        viewport.rows[19].height = 260
        scroller.layoutDidChange()
        #expect(viewport.offset == viewport.geometry.maxOffset)
    }

    @Test("New content and growth below the anchor while reading keep the row in place")
    func applyWhileReading() {
        let (scroller, viewport) = makeScroller()
        viewport.offset -= 1_000
        scroller.userDidScroll(from: viewport.offset + 1_000, isDragging: true)
        guard case .reading(let anchorID, let distance) = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        viewport.rows.append(("row-20", 500))
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop(anchorID) == distance)
    }

    @Test("A prepended page and rows growing above keep the anchor row in place")
    func prependWhileReading() {
        let (scroller, viewport) = makeScroller()
        viewport.offset = 300
        scroller.userDidScroll(from: 600, isDragging: true)
        guard case .reading(let anchorID, let distance) = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        viewport.rows.insert(contentsOf: (0..<10).map { ("older-\($0)", 150) }, at: 0)
        viewport.rows[12].height = 320
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop(anchorID) == distance)
    }

    @Test("A row cut off at the top that grows, like a late image, does not move what is read")
    func growthOfRowCutOffAtTop() {
        let (scroller, viewport) = makeScroller()
        // row-10 spans the top edge of the visible area.
        viewport.offset = viewport.frame(ofItem: "row-10")!.minY + 100 - viewport.insetTop
        scroller.userDidScroll(from: viewport.offset + 300, isDragging: true)
        #expect(scroller.mode == .reading(anchorID: "row-11", distanceFromTop: viewport.distanceFromTop("row-11")!))
        let before = viewport.distanceFromTop("row-11")
        viewport.rows[10].height += 80
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-11") == before)
    }

    @Test("A row cut off at the top that shrinks, like a diagram replacing its 160 pt placeholder, does not move what is read")
    func shrinkOfRowCutOffAtTop() {
        let (scroller, viewport) = makeScroller()
        viewport.rows[10].height = 160
        viewport.offset = viewport.frame(ofItem: "row-10")!.minY + 100 - viewport.insetTop
        scroller.userDidScroll(from: viewport.offset + 300, isDragging: true)
        #expect(scroller.mode == .reading(anchorID: "row-11", distanceFromTop: viewport.distanceFromTop("row-11")!))
        let before = viewport.distanceFromTop("row-11")
        viewport.rows[10].height = 90
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-11") == before)
    }

    @Test("A row taller than the visible area anchors itself")
    func tallRowAnchorsItself() {
        let (scroller, viewport) = makeScroller()
        viewport.rows[10].height = 2_000
        scroller.layoutDidChange()
        viewport.offset = viewport.frame(ofItem: "row-10")!.minY + 500 - viewport.insetTop
        scroller.userDidScroll(from: viewport.offset + 300, isDragging: true)
        #expect(scroller.mode == .reading(anchorID: "row-10", distanceFromTop: -500))
    }

    /// row-10 is 6000 points tall and the visible area starts this far
    /// below its top.
    private func readTallRow(at depth: CGFloat) -> (TranscriptScroller, FakeViewport) {
        let (scroller, viewport) = makeScroller()
        viewport.rows[10].height = 6_000
        scroller.layoutDidChange()
        viewport.offset = viewport.frame(ofItem: "row-10")!.minY + depth - viewport.insetTop
        scroller.userDidScroll(from: viewport.offset + 300, isDragging: true)
        #expect(scroller.mode == .reading(anchorID: "row-10", distanceFromTop: -depth))
        return (scroller, viewport)
    }

    /// The distance from the top of the visible area to a row's bottom.
    private func bottomFromTop(_ viewport: FakeViewport, _ id: String) -> CGFloat {
        viewport.frame(ofItem: id)!.maxY - viewport.geometry.visibleTop
    }

    /// The last row is the streaming answer, 6000 points tall, read a short
    /// drag up from the end, where its bottom is nearer than its top.
    private func readLiveRowNearItsBottom() -> (TranscriptScroller, FakeViewport) {
        let (scroller, viewport) = makeScroller()
        viewport.rows[19] = ("live", 6_000)
        viewport.liveID = "live"
        scroller.layoutDidChange()
        let end = viewport.offset
        viewport.offset = end - 100
        scroller.userDidScroll(from: end, isDragging: true)
        #expect(scroller.mode == .reading(anchorID: "live", distanceFromTop: viewport.distanceFromTop("live")!))
        return (scroller, viewport)
    }

    @Test("The streaming answer read near its bottom keeps the text being read in place as it grows")
    func liveAnchorGrows() {
        let (scroller, viewport) = readLiveRowNearItsBottom()
        let top = viewport.distanceFromTop("live")
        for height: CGFloat in [6_020, 6_045, 6_300] {
            viewport.rows[19].height = height
            scroller.layoutDidChange()
            #expect(viewport.distanceFromTop("live") == top)
        }
        #expect(viewport.geometry.distanceToEnd == 400)
    }

    @Test("The persisted message that replaces the streaming answer stays where the answer was", arguments: [0, 40] as [CGFloat])
    func liveAnchorPersists(extra: CGFloat) {
        let (scroller, viewport) = readLiveRowNearItsBottom()
        let top = viewport.distanceFromTop("live")
        viewport.rows[19] = ("message-20", 6_000 + extra)
        viewport.liveID = nil
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("message-20") == top)
        #expect(scroller.mode == .reading(anchorID: "message-20", distanceFromTop: top!))
    }

    @Test(
        "A 6000 pt anchor row that changes height keeps its edge nearer to what is read in place",
        arguments: [5_445, 4_000, 1_000] as [CGFloat]
    )
    func tallAnchorChangesHeight(depth: CGFloat) {
        let (scroller, viewport) = readTallRow(at: depth)
        let keepsBottom = 6_000 - depth - viewport.geometry.visibleHeight < depth
        let top = viewport.distanceFromTop("row-10")
        let bottom = bottomFromTop(viewport, "row-10")
        for height: CGFloat in [6_081, 5_990] {
            viewport.rows[10].height = height
            scroller.layoutDidChange()
            if keepsBottom {
                #expect(bottomFromTop(viewport, "row-10") == bottom)
            } else {
                #expect(viewport.distanceFromTop("row-10") == top)
            }
        }
    }

    @Test("A drag between a prepend and its correction is kept, not undone")
    func dragDuringPrepend() {
        let (scroller, viewport) = makeScroller()
        viewport.offset = 300
        scroller.userDidScroll(from: 600, isDragging: true)
        let before = viewport.distanceFromTop("row-3")!
        // The page lands: frames move down, the offset has not followed yet.
        viewport.rows.insert(contentsOf: (0..<10).map { ("older-\($0)", 150) }, at: 0)
        // The finger pulls the content 30 points further down meanwhile.
        viewport.offset -= 30
        scroller.readerMoved(by: -30)
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-3") == before + 30)
    }

    @Test("A larger bottom inset, like the keyboard, keeps following pinned")
    func keyboardWhileFollowing() {
        let (scroller, viewport) = makeScroller()
        viewport.insetBottom = 440
        scroller.layoutDidChange()
        #expect(viewport.offset == viewport.geometry.maxOffset)
    }

    @Test("A jump to a row puts its top at the top of the visible area and reads from there")
    func jumpToRow() {
        let (scroller, viewport) = makeScroller()
        scroller.scrollToItem("row-3")
        #expect(scroller.mode == .reading(anchorID: "row-3", distanceFromTop: 0))
        #expect(viewport.distanceFromTop("row-3") == 0)
    }

    @Test("An animated jump scrolls only the last screen of the way and ends where the jump does")
    func animatedJump() throws {
        let (scroller, viewport) = makeScroller()
        let start = viewport.offset
        viewport.offsets = []
        scroller.scrollToItem("row-3", animatingFrom: start)
        let last = try #require(viewport.offsets.last)
        #expect(last.animated)
        #expect(viewport.offsets.dropLast().allSatisfy { !$0.animated })
        let from = viewport.offsets[viewport.offsets.count - 2].offset
        #expect(from - last.offset == viewport.geometry.visibleHeight)
        #expect(scroller.mode == .reading(anchorID: "row-3", distanceFromTop: 0))
        #expect(viewport.distanceFromTop("row-3") == 0)
        #expect(scroller.showsJumpButton(regular: false))
    }

    @Test("A short animated jump scrolls the whole way")
    func shortAnimatedJump() throws {
        let (scroller, viewport) = makeScroller()
        scroller.scrollToItem("row-10")
        let start = viewport.offset
        viewport.offsets = []
        scroller.scrollToItem("row-9", animatingFrom: start)
        #expect(viewport.offsets.map(\.animated) == [false, false, true])
        #expect(viewport.offsets[1].offset == start)
        #expect(viewport.distanceFromTop("row-9") == 0)
    }

    @Test(
        "A jump to the last prompt while the turn streams keeps reading as output arrives",
        arguments: [false, true]
    )
    func jumpNearEndWhileStreaming(animated: Bool) throws {
        let (scroller, viewport) = makeScroller()
        // Read further up first, so the animated jump has a way to scroll.
        scroller.scrollToItem("row-5")
        let start = viewport.offset
        scroller.scrollToItem("row-18", animatingFrom: animated ? start : nil)
        // The prompt is near the end, so the jump stops at the end.
        #expect(viewport.offset == viewport.geometry.maxOffset)
        guard case .reading = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        let distance = try #require(viewport.distanceFromTop("row-18"))
        for _ in 0..<3 {
            viewport.rows[19].height += 400
            scroller.layoutDidChange()
            #expect(viewport.distanceFromTop("row-18") == distance)
        }
        #expect(viewport.offset < viewport.geometry.maxOffset)
        #expect(scroller.mode != .following)
        #expect(scroller.showsJumpButton(regular: false))
    }

    // MARK: User toggles (`userLayoutIntent`)

    @Test("Expanding a row while following keeps its header in place and stops following")
    func toggleWhileFollowing() throws {
        let (scroller, viewport) = makeScroller()
        let before = try #require(viewport.distanceFromTop("row-18"))
        scroller.userToggled("row-18", revealEnd: false)
        viewport.rows[18].height = 700
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-18") == before)
        #expect(scroller.mode != .following)
        viewport.rows.append(("row-20", 400))
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-18") == before)
    }

    @Test("A collapse near the end stays where the end leaves it as output arrives")
    func collapseAtEnd() throws {
        let (scroller, viewport) = makeScroller()
        viewport.rows[19].height = 700
        scroller.settle()
        scroller.userToggled("row-19", revealEnd: false)
        viewport.rows[19].height = 200
        scroller.layoutDidChange()
        #expect(viewport.offset == viewport.geometry.maxOffset)
        let settled = try #require(viewport.distanceFromTop("row-19"))
        viewport.rows.append(("row-20", 300))
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-19") == settled)
        #expect(scroller.mode != .following)
    }

    @Test("Revealing the last row's end follows the end again")
    func revealLast() {
        let (scroller, viewport) = makeScroller()
        scroller.userToggled("row-19", revealEnd: true)
        viewport.rows[19].height = 900
        scroller.layoutDidChange()
        #expect(scroller.mode == .following)
        #expect(viewport.offset == viewport.geometry.maxOffset)
    }

    @Test("Revealing another row scrolls its end into view, or its top when it is too tall")
    func revealOther() throws {
        let (scroller, viewport) = makeScroller()
        let geometry = viewport.geometry
        // row-10 starts 100 points above the bottom of the visible area.
        let row = try #require(viewport.frame(ofItem: "row-10"))
        viewport.offset = row.minY - geometry.insetTop - (geometry.visibleHeight - 100)
        scroller.userDidScroll(from: viewport.offset + 1, isDragging: true)
        scroller.userToggled("row-10", revealEnd: true)
        viewport.rows[10].height = 400
        scroller.layoutDidChange()
        let frame = try #require(viewport.frame(ofItem: "row-10"))
        #expect(frame.maxY - viewport.geometry.visibleTop == viewport.geometry.visibleHeight)

        scroller.userToggled("row-12", revealEnd: true)
        viewport.rows[12].height = 2_000
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop("row-12") == 0)
    }

    // MARK: Selection hold (DECISIONS D85)

    /// A long press that ends with a text selection while following.
    private func makeHeldScroller() -> (TranscriptScroller, FakeViewport) {
        let (scroller, viewport) = makeScroller()
        scroller.longPressBegan()
        scroller.longPressEnded(hasSelection: true)
        return (scroller, viewport)
    }

    @Test("A selection made while following holds the view as output arrives below")
    func selectionHolds() throws {
        let (scroller, viewport) = makeHeldScroller()
        #expect(scroller.selectionHold == .selected)
        guard case .reading(let anchorID, _) = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        let offset = viewport.offset
        let distance = try #require(viewport.distanceFromTop(anchorID))
        viewport.rows.append(("row-20", 500))
        viewport.rows[19].height = 600
        scroller.layoutDidChange()
        #expect(viewport.offset == offset)
        #expect(viewport.distanceFromTop(anchorID) == distance)
    }

    @Test("Ending the hold scrolls to the end, animated, and follows")
    func endingHoldFollows() throws {
        let (scroller, viewport) = makeHeldScroller()
        viewport.rows.append(("row-20", 500))
        scroller.layoutDidChange()
        viewport.offsets = []
        scroller.endSelectionHold()
        #expect(scroller.mode == .following)
        #expect(scroller.selectionHold == nil)
        let last = try #require(viewport.offsets.last)
        #expect(last.animated)
        #expect(last.offset == viewport.geometry.maxOffset)
    }

    @Test("The turn ending under a hold on the streaming answer keeps the hold and the persisted row in place")
    func turnEndsDuringHold() throws {
        let (scroller, viewport) = makeScroller()
        viewport.rows[19] = ("live", 6_000)
        viewport.liveID = "live"
        scroller.layoutDidChange()
        scroller.longPressBegan()
        scroller.longPressEnded(hasSelection: true)
        #expect(scroller.mode == .reading(anchorID: "live", distanceFromTop: viewport.distanceFromTop("live")!))
        let top = viewport.distanceFromTop("live")
        viewport.rows[19] = ("message-20", 6_040)
        viewport.liveID = nil
        scroller.layoutDidChange()
        #expect(scroller.selectionHold == .selected)
        #expect(viewport.distanceFromTop("message-20") == top)
        scroller.endSelectionHold()
        #expect(scroller.mode == .following)
        let last = try #require(viewport.offsets.last)
        #expect(last.offset == viewport.geometry.maxOffset)
    }

    @Test("The keyboard leaving under a hold settles at the end once, then keeps the row in place as output arrives")
    func keyboardLeavesDuringHold() throws {
        let (scroller, viewport) = makeScroller()
        viewport.insetBottom = 440
        scroller.layoutDidChange()
        scroller.longPressBegan()
        scroller.longPressEnded(hasSelection: true)
        guard case .reading(let anchorID, _) = scroller.mode else {
            Issue.record("expected reading")
            return
        }
        viewport.insetBottom = 140
        scroller.layoutDidChange()
        #expect(viewport.offset == viewport.geometry.maxOffset)
        let settled = try #require(viewport.distanceFromTop(anchorID))
        viewport.rows.append(("row-20", 500))
        scroller.layoutDidChange()
        #expect(viewport.distanceFromTop(anchorID) == settled)
        #expect(scroller.selectionHold == .selected)
    }

    @Test("A long press without a selection does not hold")
    func pressWithoutSelection() {
        let (scroller, viewport) = makeScroller()
        scroller.longPressBegan()
        #expect(scroller.selectionHold == .pressing)
        scroller.longPressEnded(hasSelection: false)
        #expect(scroller.selectionHold == nil)
        #expect(scroller.mode == .following)
        viewport.rows.append(("row-20", 500))
        scroller.layoutDidChange()
        #expect(viewport.offset == viewport.geometry.maxOffset)
    }

    @Test("A drag during the hold reads from there, and the hold's end does not jump")
    func dragDuringHold() {
        let (scroller, viewport) = makeHeldScroller()
        let previous = viewport.offset
        viewport.offset -= 300
        scroller.userDidScroll(from: previous, isDragging: true)
        #expect(scroller.selectionHold == nil)
        viewport.offsets = []
        scroller.endSelectionHold()
        #expect(viewport.offsets.isEmpty)
        #expect(scroller.mode != .following)
    }

    @Test("A long press while reading changes nothing, and its end does not scroll")
    func pressWhileReading() {
        let (scroller, viewport) = makeScroller()
        viewport.offset -= 1_000
        scroller.userDidScroll(from: viewport.offset + 1_000, isDragging: true)
        let mode = scroller.mode
        viewport.offsets = []
        scroller.longPressBegan()
        scroller.longPressEnded(hasSelection: true)
        scroller.endSelectionHold()
        #expect(scroller.selectionHold == nil)
        #expect(scroller.mode == mode)
        #expect(viewport.offsets.isEmpty)
    }

    @Test("Reaching the end by hand during the hold follows and clears the hold")
    func reachEndDuringHold() {
        let (scroller, viewport) = makeHeldScroller()
        viewport.rows.append(("row-20", 500))
        scroller.layoutDidChange()
        let previous = viewport.offset
        viewport.offset = viewport.geometry.maxOffset
        scroller.userDidScroll(from: previous, isDragging: true)
        #expect(scroller.mode == .following)
        #expect(scroller.selectionHold == nil)
        viewport.offsets = []
        scroller.endSelectionHold()
        #expect(viewport.offsets.isEmpty)
    }

    @Test("The jump button, a jump to a row and paging in history clear the hold")
    func commandsClearHold() {
        let commands: [(TranscriptScroller) -> Void] = [
            { $0.scrollToEnd(animated: false) },
            { $0.scrollToItem("row-3") },
            { $0.holdAtTop("row-0") },
        ]
        for command in commands {
            let (scroller, viewport) = makeHeldScroller()
            command(scroller)
            #expect(scroller.selectionHold == nil)
            // The scroller holds its viewport weakly.
            withExtendedLifetime(viewport) {}
        }
    }
}
