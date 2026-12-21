@testable import ConversationFeature
import Testing

/// Content keys reuse a row's hash only while the row is unchanged.
@Suite struct RowHashMemoTests {
    private let fx = WorkingFixture()

    private func row(_ text: String) -> TimelineRow {
        let message = fx.message(.assistant, [fx.text(text)], fx.at(1))
        return .message(ParsedMessageEntry(message: message, parsed: parseMessageContent(message.content)), key: "m1", isLastMessage: true)
    }

    @Test func aChangedRowUnderTheSameIDHashesAgain() {
        var memo = RowHashMemo()
        let first = row("Partial")
        #expect(memo.hash(first) == first.hashValue)
        memo.endUpdate()
        #expect(memo.hash(first) == first.hashValue)
        memo.endUpdate()
        let grown = row("Partial answer")
        #expect(grown.id == first.id)
        #expect(memo.hash(grown) == grown.hashValue)
        #expect(grown.hashValue != first.hashValue)
    }
}
