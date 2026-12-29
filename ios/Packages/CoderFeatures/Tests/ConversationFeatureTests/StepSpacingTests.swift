import SwiftUI
import Testing
@testable import ConversationFeature

@Suite("Step spacing")
struct StepSpacingTests {
    @Test("Rows have lines only between rows")
    func rows() {
        #expect(StepSpacing.all(for: [.row, .row, .row]) == [
            StepSpacing(),
            StepSpacing(hasLine: true),
            StepSpacing(hasLine: true),
        ])
    }

    @Test("Text first has space above and below")
    func textFirst() {
        #expect(StepSpacing.all(for: [.text, .row]) == [
            StepSpacing(top: 14, bottom: 16),
            StepSpacing(),
        ])
    }

    @Test("Text last has space above and below")
    func textLast() {
        #expect(StepSpacing.all(for: [.row, .text]) == [
            StepSpacing(),
            StepSpacing(top: 14, bottom: 16),
        ])
    }

    @Test("Text in the middle has space above and below")
    func textInMiddle() {
        #expect(StepSpacing.all(for: [.row, .text, .row]) == [
            StepSpacing(),
            StepSpacing(top: 14, bottom: 16),
            StepSpacing(),
        ])
    }

    @Test("Adjacent text shares twelve points")
    func adjacentText() {
        #expect(StepSpacing.all(for: [.row, .text, .text, .row]) == [
            StepSpacing(),
            StepSpacing(top: 14, bottom: 12),
            StepSpacing(top: 0, bottom: 16),
            StepSpacing(),
        ])
    }

    @Test("An empty list has no spacing")
    func empty() {
        #expect(StepSpacing.all(for: []) == [])
    }
}
