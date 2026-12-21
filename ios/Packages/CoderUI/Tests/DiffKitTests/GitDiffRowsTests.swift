import Testing
import UIKit
@testable import DiffKit

@Suite("diff rows")
struct GitDiffRowsTests {
    static let diff = """
    diff --git a/f.go b/f.go
    --- a/f.go
    +++ b/f.go
    @@ -1,4 +1,4 @@ func f()
     a
    -b
    -c
    +B
     d
    """

    @Test func unifiedRowsHaveTheHunkHeaderThenEveryLine() throws {
        let file = try #require(parseGitDiff(Self.diff).first)
        let rows = file.rows(layout: .unified)
        #expect(rows.first == .hunkHeader(index: 0, text: "@@ -1,4 +1,4 @@ func f()"))
        #expect(rows.count == 6)
        #expect(rows[2].refs == [DiffLineRef(side: .deletions, number: 2)])
        #expect(rows[4].refs == [DiffLineRef(side: .additions, number: 2)])
    }

    @Test func splitRowsPairDeletionsWithTheAdditionsAfterThem() throws {
        let file = try #require(parseGitDiff(Self.diff).first)
        let rows = file.rows(layout: .split)
        #expect(rows.count == 5)
        guard case .split(_, let left, let right) = rows[2] else {
            Issue.record("expected a split row")
            return
        }
        #expect(left?.text == "b")
        #expect(right?.text == "B")
        guard case .split(_, let unpaired, let none) = rows[3] else {
            Issue.record("expected a split row")
            return
        }
        #expect(unpaired?.text == "c")
        #expect(none == nil)
        #expect(rows[1].refs == [DiffLineRef(side: .deletions, number: 1), DiffLineRef(side: .additions, number: 1)])
    }

    private static func hunks(_ texts: [String], lastLine: Int = 9) -> [DiffHunk] {
        let lines = texts.enumerated().map { DiffLine(kind: .context, text: $1, oldNumber: $0 + 1, newNumber: $0 + 1) }
        return [DiffHunk(oldStart: 1, oldLines: lastLine, newStart: 1, newLines: lastLine, lines: lines)]
    }

    @Test func unwrappedWidthFitsTheWidestLineAfterTabStops() throws {
        let font = try #require(UIFont(name: "Menlo-Regular", size: 13))
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        // "\tab\tc" expands to "  ab  c": the second tab stops at column 4.
        let width = Self.hunks(["x", "\tab\tc"]).unwrappedRowWidth(font: font)
        #expect(width == DiffLineView.unwrappedChromeWidth(numberWidth: advance) + (7 * advance).rounded(.up))
        // A five-digit file widens the number column past its 26pt minimum.
        let wide = Self.hunks(["x"], lastLine: 10_000).unwrappedRowWidth(font: font)
        #expect(wide == DiffLineView.unwrappedChromeWidth(numberWidth: 5 * advance) + advance.rounded(.up))
    }

    @Test func unwrappedWidthMeasuresWideAndEmojiLines() throws {
        let font = try #require(UIFont(name: "Menlo-Regular", size: 13))
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        let chrome = DiffLineView.unwrappedChromeWidth(numberWidth: advance)
        let wide = "数据库连接失败🚀👩‍💻"
        let measured = (wide as NSString).size(withAttributes: [.font: font]).width
        #expect(Self.hunks([wide]).unwrappedRowWidth(font: font) == chrome + measured.rounded(.up))
        #expect(measured > CGFloat(wide.count) * advance)
    }
}
