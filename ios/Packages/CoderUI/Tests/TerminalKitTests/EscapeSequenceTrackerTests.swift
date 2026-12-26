import Testing
@testable import TerminalKit

@Suite("Escape sequence tracker")
struct EscapeSequenceTrackerTests {
    @Test("A text is inside a sequence at every byte before its end and at none after", arguments: [
        "\u{1B}[1;31m", "\u{1B}[?25h", "\u{1B}[0$p", "\u{1B}]0;title\u{07}", "\u{1B}]8;;https://coder.com\u{1B}\\",
        "\u{1B}P$q m\u{1B}\\", "\u{1B}(B", "\u{1B}7", "\u{1B}M", "é", "語", "🚀",
    ])
    func sequences(text: String) {
        var tracker = EscapeSequenceTracker()
        let bytes = Array(text.utf8)
        for byte in bytes.dropLast() {
            tracker.consume([byte])
            #expect(tracker.isInsideSequence)
        }
        tracker.consume([bytes[bytes.count - 1]])
        #expect(!tracker.isInsideSequence)
        tracker.consume("plain\r\n".utf8)
        #expect(!tracker.isInsideSequence)
    }

    @Test("A cancelled sequence and a new one inside it")
    func interrupted() {
        var tracker = EscapeSequenceTracker()
        tracker.consume("\u{1B}[3\u{18}".utf8)
        #expect(!tracker.isInsideSequence)
        tracker.consume("\u{1B}[3\u{1B}[31".utf8)
        #expect(tracker.isInsideSequence)
        tracker.consume("m".utf8)
        #expect(!tracker.isInsideSequence)
        tracker.consume("\u{1B}]0;t\u{1B}[1".utf8)
        #expect(tracker.isInsideSequence)
        tracker.consume("m".utf8)
        #expect(!tracker.isInsideSequence)
    }
}
