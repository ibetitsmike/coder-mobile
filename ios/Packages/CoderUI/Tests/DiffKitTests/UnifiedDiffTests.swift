import Testing
@testable import DiffKit

private let serverDiff = """
    --- /tmp/coder-ios-fixture/a.txt
    +++ /tmp/coder-ios-fixture/a.txt
    @@ -1 +1 @@
    -hello
    +goodbye
    """

@Test func parsesServerFixtureDiff() {
    let files = parseUnifiedDiff(serverDiff)
    #expect(files.count == 1)
    let file = files[0]
    #expect(file.oldPath == "/tmp/coder-ios-fixture/a.txt")
    #expect(file.newPath == "/tmp/coder-ios-fixture/a.txt")
    #expect(file.hunks.count == 1)
    #expect(file.additions == 1)
    #expect(file.deletions == 1)
    let hunk = file.hunks[0]
    #expect(hunk.oldStart == 1)
    #expect(hunk.oldLines == 1)
    #expect(hunk.newStart == 1)
    #expect(hunk.newLines == 1)
    #expect(hunk.lines == [
        DiffLine(kind: .deletion, text: "hello", oldNumber: 1, newNumber: nil),
        DiffLine(kind: .addition, text: "goodbye", oldNumber: nil, newNumber: 1),
    ])
}

@Test func parsesGitDiffWithTwoHunks() {
    let text = """
        diff --git a/src/app.ts b/src/app.ts
        index 1234567..89abcde 100644
        --- a/src/app.ts
        +++ b/src/app.ts
        @@ -1,4 +1,4 @@
         one
        -two
        +TWO
         three
         four
        @@ -10,3 +10,4 @@
         five
        +six
         seven
        -eight
        """
    let files = parseUnifiedDiff(text)
    #expect(files.count == 1)
    let file = files[0]
    #expect(file.oldPath == "src/app.ts")
    #expect(file.newPath == "src/app.ts")
    #expect(file.hunks.count == 2)
    #expect(file.additions == 2)
    #expect(file.deletions == 2)

    let first = file.hunks[0]
    #expect(first.oldStart == 1)
    #expect(first.oldLines == 4)
    #expect(first.newStart == 1)
    #expect(first.newLines == 4)
    #expect(first.lines == [
        DiffLine(kind: .context, text: "one", oldNumber: 1, newNumber: 1),
        DiffLine(kind: .deletion, text: "two", oldNumber: 2, newNumber: nil),
        DiffLine(kind: .addition, text: "TWO", oldNumber: nil, newNumber: 2),
        DiffLine(kind: .context, text: "three", oldNumber: 3, newNumber: 3),
        DiffLine(kind: .context, text: "four", oldNumber: 4, newNumber: 4),
    ])

    let second = file.hunks[1]
    #expect(second.oldStart == 10)
    #expect(second.oldLines == 3)
    #expect(second.newStart == 10)
    #expect(second.newLines == 4)
    #expect(second.lines == [
        DiffLine(kind: .context, text: "five", oldNumber: 10, newNumber: 10),
        DiffLine(kind: .addition, text: "six", oldNumber: nil, newNumber: 11),
        DiffLine(kind: .context, text: "seven", oldNumber: 11, newNumber: 12),
        DiffLine(kind: .deletion, text: "eight", oldNumber: 12, newNumber: nil),
    ])
}

@Test func parsesTwoFilesInOneText() {
    let text = """
        --- a/one.txt
        +++ b/one.txt
        @@ -1 +1 @@
        -a
        +A
        --- b/two.txt\t2026-01-01 10:00:00.000000000 +0000
        +++ b/two.txt\t2026-01-01 10:00:00.000000000 +0000
        @@ -1 +1 @@
        -b
        +B
        """
    let files = parseUnifiedDiff(text)
    #expect(files.count == 2)
    #expect(files[0].oldPath == "one.txt")
    #expect(files[0].newPath == "one.txt")
    #expect(files[0].hunks.count == 1)
    #expect(files[1].oldPath == "two.txt")
    #expect(files[1].newPath == "two.txt")
    #expect(files[1].hunks.count == 1)
    #expect(files[1].hunks[0].lines == [
        DiffLine(kind: .deletion, text: "b", oldNumber: 1, newNumber: nil),
        DiffLine(kind: .addition, text: "B", oldNumber: nil, newNumber: 1),
    ])
}

@Test func stripsSVNIndexHeaders() {
    let text = """
        Index: foo.txt
        ===================================================================
        --- foo.txt
        +++ foo.txt
        @@ -1 +1 @@
        -old
        +new
        """
    let files = parseUnifiedDiff(text)
    #expect(files.count == 1)
    #expect(files[0].oldPath == "foo.txt")
    #expect(files[0].newPath == "foo.txt")
    #expect(files[0].hunks.count == 1)
    #expect(files[0].hunks[0].lines == [
        DiffLine(kind: .deletion, text: "old", oldNumber: 1, newNumber: nil),
        DiffLine(kind: .addition, text: "new", oldNumber: nil, newNumber: 1),
    ])
}

@Test func ignoresNoNewlineMarkers() {
    let text = """
        --- a/last.txt
        +++ b/last.txt
        @@ -1,2 +1,2 @@
         first
        -last
        \\ No newline at end of file
        +LAST
        \\ No newline at end of file
        """
    let files = parseUnifiedDiff(text)
    #expect(files.count == 1)
    let lines = files[0].hunks[0].lines
    #expect(lines == [
        DiffLine(kind: .context, text: "first", oldNumber: 1, newNumber: 1),
        DiffLine(kind: .deletion, text: "last", oldNumber: 2, newNumber: nil),
        DiffLine(kind: .addition, text: "LAST", oldNumber: nil, newNumber: 2),
    ])
}

@Test func parsesFilePairWithoutHunks() {
    let text = "--- a/empty.txt\n+++ b/empty.txt\n"
    let files = parseUnifiedDiff(text)
    #expect(files.count == 1)
    #expect(files[0].oldPath == "empty.txt")
    #expect(files[0].newPath == "empty.txt")
    #expect(files[0].hunks.isEmpty)
    #expect(files[0].additions == 0)
    #expect(files[0].deletions == 0)
}

@Test func structuredPatchOneLineChangeMidFile() {
    let old = (1...12).map { "line \($0)" }.joined(separator: "\n")
    var newLines = (1...12).map { "line \($0)" }
    newLines[5] = "line six!"
    let hunks = structuredPatch(old: old, new: newLines.joined(separator: "\n"))
    #expect(hunks.count == 1)
    let hunk = hunks[0]
    #expect(hunk.oldStart == 2)
    #expect(hunk.oldLines == 9)
    #expect(hunk.newStart == 2)
    #expect(hunk.newLines == 9)
    #expect(hunk.lines.count == 10)
    #expect(hunk.lines[0] == DiffLine(kind: .context, text: "line 2", oldNumber: 2, newNumber: 2))
    #expect(hunk.lines[4] == DiffLine(kind: .deletion, text: "line 6", oldNumber: 6, newNumber: nil))
    #expect(hunk.lines[5] == DiffLine(kind: .addition, text: "line six!", oldNumber: nil, newNumber: 6))
    #expect(hunk.lines[9] == DiffLine(kind: .context, text: "line 10", oldNumber: 10, newNumber: 10))
}

@Test func structuredPatchDistantChangesGiveTwoHunks() {
    var oldLines = (1...20).map { "line \($0)" }
    let newLines = oldLines
    oldLines[2] = "line three!"
    oldLines[17] = "line eighteen!"
    let hunks = structuredPatch(old: oldLines.joined(separator: "\n"), new: newLines.joined(separator: "\n"))
    #expect(hunks.count == 2)
    #expect(hunks[0].oldStart == 1)
    #expect(hunks[0].newStart == 1)
    #expect(hunks[0].oldLines == 7)
    #expect(hunks[0].newLines == 7)
    #expect(hunks[1].oldStart == 14)
    #expect(hunks[1].newStart == 14)
    #expect(hunks[1].oldLines == 7)
    #expect(hunks[1].newLines == 7)
}

@Test func structuredPatchInsertionIntoEmptyText() {
    let hunks = structuredPatch(old: "", new: "a\nb\n")
    #expect(hunks.count == 1)
    let hunk = hunks[0]
    #expect(hunk.oldStart == 0)
    #expect(hunk.oldLines == 0)
    #expect(hunk.newStart == 1)
    #expect(hunk.newLines == 2)
    #expect(hunk.lines == [
        DiffLine(kind: .addition, text: "a", oldNumber: nil, newNumber: 1),
        DiffLine(kind: .addition, text: "b", oldNumber: nil, newNumber: 2),
    ])
}

@Test func structuredPatchIdenticalTextsGiveNoHunks() {
    #expect(structuredPatch(old: "a\nb\nc", new: "a\nb\nc").isEmpty)
    #expect(structuredPatch(old: "", new: "").isEmpty)
}

@Test func buildEditDiffShiftsTwoEdits() {
    let edits = [
        (search: "one\ntwo\nthree", replace: "one\nTWO\nthree"),
        (search: "four\nfive", replace: "four\nFIVE\nsix"),
    ]
    let file = buildEditDiff(path: "/tmp/x.txt", edits: edits)
    #expect(file != nil)
    let diff = file!
    #expect(diff.oldPath == "tmp/x.txt")
    #expect(diff.newPath == "tmp/x.txt")
    #expect(diff.hunks.count == 2)
    #expect(diff.additions == 3)
    #expect(diff.deletions == 2)

    let first = diff.hunks[0]
    #expect(first.oldStart == 1)
    #expect(first.oldLines == 3)
    #expect(first.newStart == 1)
    #expect(first.newLines == 3)
    #expect(first.lines[1] == DiffLine(kind: .deletion, text: "two", oldNumber: 2, newNumber: nil))
    #expect(first.lines[2] == DiffLine(kind: .addition, text: "TWO", oldNumber: nil, newNumber: 2))

    let second = diff.hunks[1]
    #expect(second.oldStart == 4)
    #expect(second.oldLines == 2)
    #expect(second.newStart == 4)
    #expect(second.newLines == 3)
    #expect(second.lines == [
        DiffLine(kind: .context, text: "four", oldNumber: 4, newNumber: 4),
        DiffLine(kind: .deletion, text: "five", oldNumber: 5, newNumber: nil),
        DiffLine(kind: .addition, text: "FIVE", oldNumber: nil, newNumber: 5),
        DiffLine(kind: .addition, text: "six", oldNumber: nil, newNumber: 6),
    ])
}

@Test func buildEditDiffWithOnlyEmptySearches() {
    let diff = buildEditDiff(path: "a.txt", edits: [(search: "", replace: "x")])
    #expect(diff != nil)
    #expect(diff?.oldPath == "a.txt")
    #expect(diff?.newPath == "a.txt")
    #expect(diff?.hunks.isEmpty == true)
    #expect(buildEditDiff(path: "a.txt", edits: []) == nil)
}

@Test func buildWriteFileDiffAddsWholeContent() {
    let file = buildWriteFileDiff(path: "notes.md", content: "a\nb\n")
    #expect(file != nil)
    let diff = file!
    #expect(diff.oldPath == "notes.md")
    #expect(diff.newPath == "notes.md")
    #expect(diff.additions == 2)
    #expect(diff.deletions == 0)
    #expect(diff.hunks.count == 1)
    let hunk = diff.hunks[0]
    #expect(hunk.oldStart == 0)
    #expect(hunk.oldLines == 0)
    #expect(hunk.newStart == 1)
    #expect(hunk.newLines == 2)
    #expect(hunk.lines == [
        DiffLine(kind: .addition, text: "a", oldNumber: nil, newNumber: 1),
        DiffLine(kind: .addition, text: "b", oldNumber: nil, newNumber: 2),
    ])
    #expect(buildWriteFileDiff(path: "notes.md", content: "") == nil)
}

@Test func largeCompletelyDifferentEditUsesFallback() throws {
    let oldLines = (0..<10_000).map { "old \($0)" }
    let newLines = (0..<10_000).map { "new \($0)" }
    let start = ContinuousClock.now
    let hunks = structuredPatch(old: oldLines.joined(separator: "\n"), new: newLines.joined(separator: "\n"))
    #expect(ContinuousClock.now - start < .seconds(2))
    #expect(hunks.count == 1)
    let lines = try #require(hunks.first).lines
    #expect(lines.count == 20_000)
    #expect(lines.prefix(10_000).enumerated().allSatisfy { item in
        item.element == DiffLine(kind: .deletion, text: "old \(item.offset)", oldNumber: item.offset + 1, newNumber: nil)
    })
    #expect(lines.suffix(10_000).enumerated().allSatisfy { item in
        item.element == DiffLine(kind: .addition, text: "new \(item.offset)", oldNumber: nil, newNumber: item.offset + 1)
    })
}

@Test func largeSingleLineChangeKeepsContext() throws {
    let oldLines = (0..<10_000).map { "line \($0)" }
    var newLines = oldLines
    newLines[5_000] = "changed"
    let hunks = structuredPatch(old: oldLines.joined(separator: "\n"), new: newLines.joined(separator: "\n"))
    #expect(hunks.count == 1)
    let hunk = try #require(hunks.first)
    #expect(hunk.oldStart == 4_997)
    #expect(hunk.newStart == 4_997)
    #expect(hunk.oldLines == 9)
    #expect(hunk.newLines == 9)
    #expect(hunk.lines.count == 10)
    #expect(hunk.lines.prefix(4).allSatisfy { $0.kind == .context })
    #expect(hunk.lines.suffix(4).allSatisfy { $0.kind == .context })
    #expect(hunk.lines[4] == DiffLine(kind: .deletion, text: "line 5000", oldNumber: 5_001, newNumber: nil))
    #expect(hunk.lines[5] == DiffLine(kind: .addition, text: "changed", oldNumber: nil, newNumber: 5_001))
    #expect(hunk.lines.last == DiffLine(kind: .context, text: "line 5004", oldNumber: 5_005, newNumber: 5_005))
}

@Test func editBudgetIsSharedByEdits() throws {
    let edits: [(search: String, replace: String)] = [
        (search: "one\ntwo", replace: "one\nTWO"),
        (search: "four\nfive\nsix", replace: "FOUR\nFIVE\nSIX"),
    ]
    var budget = 9
    let diff = try #require(buildEditDiff(path: "x.txt", edits: edits, budget: &budget))
    #expect(budget == 0)
    #expect(diff.hunks.count == 2)
    #expect(diff.hunks[0].lines[1] == DiffLine(kind: .deletion, text: "two", oldNumber: 2, newNumber: nil))
    #expect(diff.hunks[0].lines[2] == DiffLine(kind: .addition, text: "TWO", oldNumber: nil, newNumber: 2))
    let second = diff.hunks[1]
    #expect(second.oldStart == 3)
    #expect(second.newStart == 3)
    let oldWords = ["four", "five", "six"]
    let newWords = ["FOUR", "FIVE", "SIX"]
    #expect(second.lines.prefix(3).enumerated().allSatisfy { item in
        item.element == DiffLine(kind: .deletion, text: oldWords[item.offset], oldNumber: item.offset + 3, newNumber: nil)
    })
    #expect(second.lines.suffix(3).enumerated().allSatisfy { item in
        item.element == DiffLine(kind: .addition, text: newWords[item.offset], oldNumber: nil, newNumber: item.offset + 3)
    })
}

@Test func trimmedDiffRoundTripsSeededTexts() {
    var random = DiffRandom(seed: 42)
    let words = ["alpha", "beta", "gamma", "delta"]
    for _ in 0..<200 {
        let oldCount = Int(random.next() % 13)
        let newCount = Int(random.next() % 13)
        var old = (0..<oldCount).map { _ in words[Int(random.next() % 4)] }
        var new = (0..<newCount).map { _ in words[Int(random.next() % 4)] }
        if !old.isEmpty, !new.isEmpty {
            old[0] = "alpha"
            new[0] = "alpha"
        }
        if old.count > 1, new.count > 1 {
            old[old.count - 1] = "delta"
            new[new.count - 1] = "delta"
        }
        let wholeBudget = (old.count + 1) * (new.count + 1)
        var budget = wholeBudget - 1
        let hunks = structuredPatch(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"), context: 100, budget: &budget)
        if !old.isEmpty, !new.isEmpty {
            #expect(budget < wholeBudget - 1)
        }
        #expect(applyDiff(hunks, to: old) == new)
    }
}

private func applyDiff(_ hunks: [DiffHunk], to old: [String]) -> [String] {
    var result: [String] = []
    var position = 0
    for hunk in hunks {
        let start = hunk.oldLines == 0 ? hunk.oldStart : hunk.oldStart - 1
        result.append(contentsOf: old[position..<start])
        result.append(contentsOf: hunk.lines.filter { $0.kind != .deletion }.map(\.text))
        position = start + hunk.oldLines
    }
    result.append(contentsOf: old[position...])
    return result
}

private struct DiffRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
