import Testing
@testable import DiffKit

/// The number column width and tab expansion the web's diff renderer uses
/// (`@pierre/diffs` 1.5.1).
@Suite("diff gutter and tabs")
struct DiffGutterTests {
    private func hunk(_ oldStart: Int, _ oldLines: Int, _ newStart: Int, _ newLines: Int) -> DiffHunk {
        DiffHunk(oldStart: oldStart, oldLines: oldLines, newStart: newStart, newLines: newLines, lines: [])
    }

    @Test func digitsCountTheLastHunksEndOnEitherSide() {
        #expect([DiffHunk]().lineNumberDigits == 1)
        #expect([hunk(52, 4, 52, 4)].lineNumberDigits == 2)
        #expect([hunk(997, 4, 997, 4)].lineNumberDigits == 4)
        #expect([hunk(9998, 2, 9998, 3)].lineNumberDigits == 5)
        // A deleted tail ends the old side past the new one.
        #expect([hunk(95, 6, 95, 2)].lineNumberDigits == 3)
        // An empty side ends at its start, not one before it.
        #expect([hunk(0, 0, 1, 9)].lineNumberDigits == 1)
        #expect([hunk(1, 2, 1, 2), hunk(100, 1, 100, 1)].lineNumberDigits == 3)
    }

    @Test func tabsAdvanceToTheNextMultipleOfTwoColumns() {
        #expect(expandingTabs("\ta") == "  a")
        #expect(expandingTabs("\t\ta") == "    a")
        #expect(expandingTabs("a\tb") == "a b")
        #expect(expandingTabs("ab\tc") == "ab  c")
        #expect(expandingTabs("x := 1\t// one") == "x := 1  // one")
        #expect(expandingTabs("no tabs") == "no tabs")
    }
}
