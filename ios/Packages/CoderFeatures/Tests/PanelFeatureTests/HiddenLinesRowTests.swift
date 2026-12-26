import DiffKit
import Testing
@testable import PanelFeature

struct HiddenLinesRowTests {
    private static let patch = """
    diff --git a/f b/f
    --- a/f
    +++ b/f
    @@ -26 +26 @@
    -old
    +new
    @@ -53 +53 @@
    -old
    +new
    """

    private static func hiddenLines() throws -> [HiddenLines] {
        let file = try #require(parseGitDiff(patch).first)
        let expanded = try #require(file.expanded(with: nil, opened: [:]))
        return expanded.hidden.compactMap { $0 }
    }

    @Test func labels() throws {
        let lines = try Self.hiddenLines()
        #expect(lines.map { $0.count } == [25, 26, nil])
        #expect(HiddenLinesRow.label(lines[2]) == "More unchanged context may be available")
        var one = lines[0]
        one.count = 1
        #expect(HiddenLinesRow.label(one) == "1 unmodified line")
        var twentyFour = lines[0]
        twentyFour.count = 24
        #expect(HiddenLinesRow.label(twentyFour) == "24 unmodified lines")
    }

    @Test func singleTap() throws {
        let lines = try Self.hiddenLines()
        #expect(HiddenLinesRow.singleTap(lines[0]) == .end)
        #expect(HiddenLinesRow.singleTap(lines[1]) == .all)
        #expect(HiddenLinesRow.singleTap(lines[2]) == .start)
    }
}
