import CoreGraphics
import Testing
@testable import ConversationFeature

/// How tall the composer and its text may be between the top bars and the
/// keyboard.
@Suite struct ComposerRoomTests {
    @Test func theTextGetsWhatTheRestOfTheComposerLeaves() {
        // An iPhone at the largest text size with the keyboard up: the
        // queued message, the controls and the text make 641 of a 414 room.
        let limits = ComposerView.roomLimits(top: 101, bottom: 515, composerHeight: 641, textHeight: 384)
        #expect(limits.composer == 414 - ComposerView.roomMargin)
        #expect(limits.text == 414 - ComposerView.roomMargin - (641 - 384))
    }

    @Test func theTextLimitHoldsStillAsTheTextGrowsIntoIt() {
        let before = ComposerView.roomLimits(top: 101, bottom: 515, composerHeight: 400, textHeight: 143)
        let after = ComposerView.roomLimits(top: 101, bottom: 515, composerHeight: 600, textHeight: 343)
        #expect(before.text == after.text)
    }

    @Test(arguments: [(true, 58, 22), (true, 124, 110), (false, 98, 22), (false, 186, 110)] as [(Bool, CGFloat, CGFloat)])
    func theRoomToTypeIsTheSameForATextOfAnyLength(isOneRow: Bool, composerHeight: CGFloat, textHeight: CGFloat) {
        let height = ComposerView.typingHeight(composerHeight: composerHeight, textHeight: textHeight, line: 22, isOneRow: isOneRow)
        #expect(height == (isOneRow ? 58 : 98))
    }

    @Test func aCardGivesWayOnlyToAFocusedFieldWithoutRoom() {
        #expect(ComposerView.fitsCard(144, room: 200, typingHeight: nil))
        #expect(!ComposerView.fitsCard(144, room: 200, typingHeight: 62))
        #expect(ComposerView.fitsCard(144, room: 144 + 62 + ComposerView.roomMargin, typingHeight: 62))
    }

    @Test func restingComposerCountsTheHomeIndicatorTowardTheGap() {
        #expect(ComposerView.bottomPadding(homeIndicatorInset: 0, keyboardUp: false) == 8)
        for inset: CGFloat in [8, 20, 24, 34] {
            #expect(inset + ComposerView.bottomPadding(homeIndicatorInset: inset, keyboardUp: false) == 16)
        }
    }

    @Test func keyboardGapIsIndependentOfTheHomeIndicator() {
        for inset: CGFloat in [0, 20, 34] {
            #expect(ComposerView.bottomPadding(homeIndicatorInset: inset, keyboardUp: true) == 8)
        }
    }

    @Test func aDockedKeyboardSetsTheBottom() {
        let window = CGRect(x: 0, y: 0, width: 390, height: 844)
        #expect(ScreenRoom.bottom(safeBottom: 810, keyboard: CGRect(x: 0, y: 508, width: 390, height: 336), window: window) == 508)
        // The shortcuts bar of a hardware keyboard.
        #expect(ScreenRoom.bottom(safeBottom: 810, keyboard: CGRect(x: 0, y: 789, width: 390, height: 55), window: window) == 789)
    }

    @Test func languageBarReservesOnlyItsOverlapAboveTheHomeIndicator() {
        let window = CGRect(x: 0, y: 0, width: 1210, height: 834)
        let bar = CGRect(x: 0, y: 765.5, width: 1210, height: 68.5)
        #expect(ScreenRoom.shortcutsBarInset(keyboard: bar, window: window, safeAreaBottom: 20) == 48.5)
        #expect(ScreenRoom.shortcutsBarInset(keyboard: bar, window: window, safeAreaBottom: 0) == 68.5)
    }

    @Test func onlyADockedShortcutsBarOverridesKeyboardAvoidance() {
        let window = CGRect(x: 0, y: 0, width: 834, height: 1210)
        let bar = CGRect(x: 0, y: 1144, width: 834, height: 66)
        #expect(ScreenRoom.shortcutsBarInset(keyboard: bar, window: window, safeAreaBottom: 20) == 46)
        let software = CGRect(x: 0, y: 870, width: 834, height: 340)
        let others: [CGRect?] = [nil, .zero, software, software.offsetBy(dx: 0, dy: 280),
                                 bar.offsetBy(dx: 0, dy: -80), bar.offsetBy(dx: 0, dy: 50), bar.offsetBy(dx: 834, dy: 0)]
        for frame in others {
            #expect(ScreenRoom.shortcutsBarInset(keyboard: frame, window: window, safeAreaBottom: 20) == nil)
        }
    }

    @Test func aHiddenOrFloatingKeyboardLeavesTheSafeAreaBottom() {
        let window = CGRect(x: 0, y: 0, width: 1032, height: 1376)
        #expect(ScreenRoom.bottom(safeBottom: 1356, keyboard: nil, window: window) == 1356)
        #expect(ScreenRoom.bottom(safeBottom: 1356, keyboard: CGRect(x: 0, y: 1376, width: 1032, height: 300), window: window) == 1356)
        #expect(ScreenRoom.bottom(safeBottom: 1356, keyboard: CGRect(x: 300, y: 700, width: 320, height: 250), window: window) == 1356)
        #expect(ScreenRoom.bottom(safeBottom: 1356, keyboard: .zero, window: window) == 1356)
    }

    @Test("Heights that differ only in their last bits are the same height, so the layout settles")
    func heightsSettle() {
        let height: CGFloat = 97 / 3
        #expect(height != height.nextUp)
        #expect(ComposerView.settled(height) == ComposerView.settled(height.nextUp))
        #expect(abs(ComposerView.settled(height) - height) < 0.01)
    }
}
