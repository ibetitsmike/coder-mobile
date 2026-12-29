import CoreGraphics
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Transcript toggle motion")
struct TranscriptToggleMotionTests {
    @Test func aRowOpeningInPlaceKeepsItsTopAndMovesItsBottom() {
        let old = CGRect(x: 0, y: 100, width: 390, height: 40)
        let new = CGRect(x: 0, y: 100, width: 390, height: 100)
        let shifts = TranscriptToggleMotion.shifts(from: old, to: new)
        #expect(shifts.above == 0)
        #expect(shifts.below == -60)
    }

    @Test func aRowClosingMovesItsBottomUp() {
        let old = CGRect(x: 0, y: 100, width: 390, height: 100)
        let new = CGRect(x: 0, y: 100, width: 390, height: 40)
        let shifts = TranscriptToggleMotion.shifts(from: old, to: new)
        #expect(shifts.above == 0)
        #expect(shifts.below == 60)
    }

    @Test func aRowOpeningWhileTheOffsetMovesUpChangesBothEdges() {
        let old = CGRect(x: 0, y: 100, width: 390, height: 40)
        let new = CGRect(x: 0, y: 80, width: 390, height: 100)
        let shifts = TranscriptToggleMotion.shifts(from: old, to: new)
        #expect(shifts.above == 20)
        #expect(shifts.below == -40)
    }
}
