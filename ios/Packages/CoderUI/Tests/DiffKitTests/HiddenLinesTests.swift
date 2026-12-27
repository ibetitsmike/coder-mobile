import Foundation
import Testing
@testable import DiffKit

@Suite("local diff hidden lines")
struct HiddenLinesTests {
    private struct Contract: Decodable {
        let cases: [Case]
    }

    private struct Case: Decodable {
        let name: String
        let patch: String
        let contents: String
        let old: String?
    }

    private static var contractURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("shared/fixtures/contracts/local-diff-lines.json")
    }

    private static func numbered(_ range: ClosedRange<Int>) -> String {
        range.map { "line \($0)\n" }.joined()
    }

    private static func allOpened(for file: GitFileDiff) -> [Int: OpenedLines] {
        Dictionary(uniqueKeysWithValues: (0...file.hunks.count).map {
            ($0, OpenedLines(fromStart: Int.max, fromEnd: Int.max))
        })
    }

    private func checkHunkMetadata(_ hunk: DiffHunk, name: String) {
        let old = hunk.lines.compactMap { $0.oldNumber }
        let new = hunk.lines.compactMap { $0.newNumber }
        #expect(hunk.oldLines == old.count, Comment(rawValue: name))
        #expect(hunk.newLines == new.count, Comment(rawValue: name))
        if let first = old.first {
            #expect(hunk.oldStart == first, Comment(rawValue: name))
        } else if let firstNew = new.first {
            #expect(hunk.oldStart == firstNew - 1, Comment(rawValue: name))
        }
        if let first = new.first {
            #expect(hunk.newStart == first, Comment(rawValue: name))
        } else if let firstOld = old.first {
            #expect(hunk.newStart == firstOld - 1, Comment(rawValue: name))
        }
    }

    @Test("the shared cases restore both sides or reject the file")
    func sharedCases() throws {
        let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: Self.contractURL))
        for testCase in contract.cases {
            let files = parseGitDiff(testCase.patch)
            #expect(files.count == 1, Comment(rawValue: testCase.name))
            guard let file = files.first else { continue }
            let text = WorkspaceText(testCase.contents)
            #expect(file.isExpandable, Comment(rawValue: testCase.name))
            #expect(file.matches(text) == (testCase.old != nil), Comment(rawValue: testCase.name))
            guard let old = testCase.old else { continue }
            let expanded = try #require(file.expanded(with: text, opened: Self.allOpened(for: file)))
            #expect(expanded.hidden.allSatisfy { $0 == nil }, Comment(rawValue: testCase.name))
            let lines = expanded.file.hunks.flatMap { $0.lines }
            let oldLines = lines.filter { $0.oldNumber != nil }
            let newLines = lines.filter { $0.newNumber != nil }
            #expect(oldLines.map(\.text) == WorkspaceText(old).lines, Comment(rawValue: testCase.name))
            #expect(newLines.map(\.text) == text.lines, Comment(rawValue: testCase.name))
            #expect(oldLines.map { $0.oldNumber! } == oldLines.indices.map { $0 + 1 }, Comment(rawValue: testCase.name))
            #expect(newLines.map { $0.newNumber! } == newLines.indices.map { $0 + 1 }, Comment(rawValue: testCase.name))
            for hunk in expanded.file.hunks { checkHunkMetadata(hunk, name: testCase.name) }
        }
    }

    private static let stretchPatch = """
    diff --git a/f b/f
    index 1..2 100644
    --- a/f
    +++ b/f
    @@ -149,3 +149,4 @@ fun
     line 149
    -line 150
    +LINE 150
    +extra
     line 151
    """

    private static var stretchText: WorkspaceText {
        WorkspaceText(numbered(1...149) + "LINE 150\nextra\n" + numbered(151...400))
    }

    @Test("each stretch says how many lines it hides and opens in steps")
    func stretches() throws {
        let file = try #require(parseGitDiff(Self.stretchPatch).first)
        let withoutText = try #require(file.expanded(with: nil, opened: [:]))
        let expectedHidden: [HiddenLines?] = [
            HiddenLines(stretch: 0, count: 148, isFirst: true, isLast: false),
            HiddenLines(stretch: 1, count: nil, isFirst: false, isLast: true),
        ]
        #expect(withoutText.hidden == expectedHidden)
        let text = Self.stretchText
        #expect(file.matches(text))
        let shown = try #require(file.expanded(with: text, opened: [
            0: OpenedLines(fromEnd: 100),
            1: OpenedLines(fromStart: 100),
        ]))
        let remainingCounts = shown.hidden.compactMap { $0 }.map { $0.count ?? -1 }
        #expect(remainingCounts == [48, 149])
        #expect(shown.hidden[0]?.opensInSteps == false)
        #expect(shown.hidden[1]?.opensInSteps == true)
        #expect(shown.file.hunks.count == 1)
        #expect(shown.file.hunks[0].lines[0] == DiffLine(kind: .context, text: "line 49", oldNumber: 49, newNumber: 49))
        #expect(shown.file.hunks[0].lines.last == DiffLine(kind: .context, text: "line 251", oldNumber: 251, newNumber: 252))
        #expect(shown.file.additions == file.additions)
        for hunk in shown.file.hunks { checkHunkMetadata(hunk, name: "stretches") }
        let full = try #require(file.expanded(with: text, opened: Self.allOpened(for: file)))
        #expect(full.file.content(startLine: 48, endLine: 49, side: .deletions) == "line 48\nline 49")
        #expect(full.file.content(startLine: 48, endLine: 49, side: .additions) == "line 48\nline 49")
    }

    @Test(arguments: [DiffLayout.unified, .split])
    func rowsReplaceTheHunkHeader(_ layout: DiffLayout) throws {
        let file = try #require(parseGitDiff(Self.stretchPatch).first)
        let expanded = try #require(file.expanded(with: nil, opened: [:]))
        let rows = expanded.rows(layout: layout)
        guard let firstRow = rows.first, case .hiddenLines(_, let first) = firstRow else {
            Issue.record("first row is not hidden lines")
            return
        }
        #expect(first.count == 148)
        guard let lastRow = rows.last, case .hiddenLines(_, let last) = lastRow else {
            Issue.record("last row is not hidden lines")
            return
        }
        #expect(last.count == nil)
        #expect(!rows.contains { if case .hunkHeader = $0 { true } else { false } })
        #expect(rows.enumerated().allSatisfy { $0.element.id == $0.offset })
    }

    @Test(arguments: [DiffLayout.unified, .split])
    func rowsWithoutHiddenLines(_ layout: DiffLayout) throws {
        let file = try #require(parseGitDiff(Self.stretchPatch).first)
        let expanded = try #require(file.expanded(with: Self.stretchText, opened: Self.allOpened(for: file)))
        let rows = expanded.rows(layout: layout)
        #expect(!rows.contains { if case .hiddenLines = $0 { true } else { false } })
        #expect(!rows.contains { if case .hunkHeader = $0 { true } else { false } })
        guard let first = rows.first else {
            Issue.record("no rows")
            return
        }
        if layout == .unified {
            guard case .unified(_, let line) = first else {
                Issue.record("first row is not unified")
                return
            }
            #expect(line.oldNumber == 1)
        } else {
            guard case .split(_, let left, _) = first else {
                Issue.record("first row is not split")
                return
            }
            #expect(left?.oldNumber == 1)
        }
    }

    private func diffWithHeader(_ header: String) -> GitFileDiff? {
        parseGitDiff("diff --git a/f b/f\n\(header)\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-a\n+b\n").first
    }

    @Test("only text files with a visible change can open")
    func expandable() throws {
        let regular = try #require(diffWithHeader("index 1..2 100644"))
        #expect(regular.isExpandable)
        let symlink = try #require(diffWithHeader("index 1..2 120000"))
        #expect(!symlink.isExpandable)
        let submodule = try #require(diffWithHeader("index 1..2 160000"))
        #expect(!submodule.isExpandable)
        let newMode = try #require(diffWithHeader("new mode 120000"))
        #expect(!newMode.isExpandable)
        let added = try #require(parseGitDiff("--- /dev/null\n+++ b/f\n@@ -0,0 +1 @@\n+a\n").first)
        #expect(!added.isExpandable)
        let deleted = try #require(parseGitDiff("--- a/f\n+++ /dev/null\n@@ -1 +0,0 @@\n-a\n").first)
        #expect(!deleted.isExpandable)
        let binary = try #require(diffWithHeader("index 1..2 100644\nBinary files a/f and b/f differ"))
        #expect(!binary.isExpandable)
        let renamed = try #require(parseGitDiff("diff --git a/f b/g\nrename from f\nrename to g\n").first)
        #expect(!renamed.isExpandable)
    }

    @Test("matching compares UTF-8 bytes and rejects malformed hunks")
    func malformedAndUnicode() throws {
        let composed = "caf\u{00E9}"
        let decomposed = "cafe\u{0301}"
        func file(_ line: String) -> GitFileDiff? {
            parseGitDiff("diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-old\n+\(line)\n").first
        }
        let composedFile = try #require(file(composed))
        #expect(composedFile.matches(WorkspaceText(composed + "\n")))
        #expect(!composedFile.matches(WorkspaceText(decomposed + "\n")))
        let decomposedFile = try #require(file(decomposed))
        #expect(!decomposedFile.matches(WorkspaceText(composed + "\n")))

        let cut = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
        """).first)
        #expect(!cut.matches(WorkspaceText("one\nTWO\n")))

        let cutAddition = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1,2 @@
        -one
        +ONE
        """).first)
        #expect(!cutAddition.matches(WorkspaceText("ONE\ntwo\n")))

        let overlapping = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        @@ -2,2 +2,2 @@
         two
        -THREE
        +3
        """).first)
        #expect(overlapping.hunks.count == 2)
        #expect(!overlapping.matches(WorkspaceText("one\nTWO\nthree\n")))

        let hugeFile = parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -10000000000,10000000000 +10000000000,10000000000 @@
        -a
        +b
        """).first
        #expect(hugeFile?.hunks.isEmpty == true)
        #expect(hugeFile?.expanded(with: WorkspaceText("b\n"), opened: [:]) == nil)
    }

    @Test("a zero start with lines is parsed but cannot be expanded")
    func zeroStart() throws {
        let file = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -0 +1 @@
        -a
        +b
        """).first)
        #expect(file.hunks.count == 1)
        #expect(!file.matches(WorkspaceText("b\n")))
        #expect(file.expanded(with: WorkspaceText("b\n"), opened: [:]) == nil)
    }

    @Test("one hidden line opens without a request")
    func oneHiddenLine() throws {
        let file = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1 @@
        -a
        +A
        @@ -3 +3 @@
        -c
        +C
        """).first)
        let text = WorkspaceText("A\nb\nC\n")
        #expect(file.matches(text))
        let expanded = try #require(file.expanded(with: text, opened: [:]))
        #expect(expanded.hidden.allSatisfy { $0 == nil })
        #expect(expanded.file.hunks[1].lines.first == DiffLine(
            kind: .context, text: "b", oldNumber: 2, newNumber: 2))
    }

    @Test("opening both ends leaves the middle hidden")
    func opensBothEnds() throws {
        let file = try #require(parseGitDiff("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1 @@
        -a
        +A
        @@ -252 +252 @@
        -c
        +C
        """).first)
        let text = WorkspaceText("A\n" + Self.numbered(2...251) + "C\n")
        let expanded = try #require(file.expanded(with: text, opened: [
            1: OpenedLines(fromStart: 100, fromEnd: 100),
        ]))
        #expect(expanded.hidden[1]?.count == 50)
        #expect(expanded.file.hunks[0].lines.suffix(100).map(\.text) ==
            (2...101).map { "line \($0)" })
        #expect(expanded.file.hunks[1].lines.prefix(100).map(\.text) ==
            (152...251).map { "line \($0)" })
    }

    private func firstHunk(_ patch: String) throws -> DiffHunk {
        let file = try #require(parseGitDiff(patch).first)
        return try #require(file.hunks.first)
    }

    @Test("the parser records no-newline markers on either side")
    func newlineFlags() throws {
        let deletion = try firstHunk("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1 @@
        -old
        \\ No newline at end of file
        +new
        """)
        #expect(deletion.oldEndsWithoutNewline)
        #expect(!deletion.newEndsWithoutNewline)

        let addition = try firstHunk("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1 @@
        -old
        +new
        \\ No newline at end of file
        """)
        #expect(!addition.oldEndsWithoutNewline)
        #expect(addition.newEndsWithoutNewline)

        let context = try firstHunk("""
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1 +1 @@
         same
        \\ No newline at end of file
        """)
        #expect(context.oldEndsWithoutNewline)
        #expect(context.newEndsWithoutNewline)
    }
}
