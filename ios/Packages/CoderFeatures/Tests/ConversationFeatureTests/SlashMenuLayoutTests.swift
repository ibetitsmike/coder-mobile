import DesignKit
import Testing
@testable import ConversationFeature

/// Where the "/" menu sits over the composer, and how tall it may grow.
@Suite struct SlashMenuLayoutTests {
    @Test func aTallRoomKeepsTheWebCapAboveTheComposer() {
        let placement = SlashMenuLayout.placement(room: 600, anchorHeight: 120, menuHeight: 288)
        #expect(placement.maxHeight == 288)
        #expect(placement.top == -296)
        #expect(SlashMenuLayout.placement(room: nil, anchorHeight: 0, menuHeight: 288).maxHeight == 288)
    }

    @Test func aShortRoomShrinksTheMenuToStayBelowTheBars() {
        // A long message with the keyboard up leaves 185 points between the
        // bars and the composer: the gap and the margin come off.
        let placement = SlashMenuLayout.placement(room: 185, anchorHeight: 150, menuHeight: 169)
        #expect(placement.maxHeight == 169)
        #expect(placement.top == -177)
    }

    @Test func fewRowsStayAboveTheComposer() {
        let placement = SlashMenuLayout.placement(room: 185, anchorHeight: 150, menuHeight: 60)
        #expect(placement.top == -68)
    }

    @Test func withoutRoomAboveTheMenuCoversTheComposerBelowTheBars() {
        // Landscape with the keyboard up: the composer reaches up under
        // the bar.
        let placement = SlashMenuLayout.placement(room: -20, anchorHeight: 160, menuHeight: 120)
        #expect(placement.maxHeight == SlashMenuLayout.shortRoomHeight)
        #expect(placement.top == 28)
        // A composer shorter than two rows: the menu ends at its bottom.
        let short = SlashMenuLayout.placement(room: -20, anchorHeight: 90, menuHeight: 62)
        #expect(short.maxHeight == 62)
        #expect(short.top == 28)
    }

    @Test func aScaledShortRoomCoversTheComposerOnlyWhenTheRoomIsShort() {
        // The 17e at AX5 without the keyboard: the scaled two rows (400)
        // are taller than the room above (374), which still holds rows.
        let roomy = SlashMenuLayout.placement(room: 390, anchorHeight: 300, menuHeight: 374, shortRoomHeight: 400, minimumRoom: 120, cap: 900)
        #expect(roomy.maxHeight == 374)
        #expect(roomy.top == -382)
        // With the keyboard up the room is short: the menu covers it.
        let short = SlashMenuLayout.placement(room: 60, anchorHeight: 300, menuHeight: 352, shortRoomHeight: 400, minimumRoom: 120, cap: 900)
        #expect(short.maxHeight == 352)
        #expect(short.top == -52)
    }
}
