import Testing
@testable import DiffKit

@Suite("git diff parsing (parseDiff.ts)")
struct GitDiffTests {
    static let sample = """
    diff --git a/provisionerd/runner.go b/provisionerd/runner.go
    index 3b18e51..a9c2f04 100644
    --- a/provisionerd/runner.go
    +++ b/provisionerd/runner.go
    @@ -212,5 +212,6 @@ func (r *Runner) heartbeat(ctx context.Context) {
     \tticker := r.clock.NewTicker(
    -\t\ttime.Second)
    +\t\tr.updateInterval, "heartbeat")
     \tdefer ticker.Stop()
    -\ttime.Sleep(50 * time.Millisecond)
    +\tdeadline := time.Now().Add(r.timeout)
    +\tr.flushed = make(chan struct{})
    diff --git a/docs/new.md b/docs/new.md
    new file mode 100644
    index 0000000..e69de29
    --- /dev/null
    +++ b/docs/new.md
    @@ -0,0 +1,2 @@
    +# New
    +text
    \\ No newline at end of file
    diff --git a/old.txt b/old.txt
    deleted file mode 100644
    index e69de29..0000000
    --- a/old.txt
    +++ /dev/null
    @@ -1 +0,0 @@
    -gone
    diff --git a/a.go b/b.go
    similarity index 100%
    rename from a.go
    rename to b.go
    diff --git a/img.png b/img.png
    index 1111111..2222222 100644
    Binary files a/img.png and b/img.png differ

    """

    @Test("Files, names, change types and stats")
    func files() {
        let files = parseGitDiff(Self.sample)
        #expect(files.map(\.name) == ["provisionerd/runner.go", "docs/new.md", "old.txt", "b.go", "img.png"])
        #expect(files.map(\.change) == [.modified, .added, .deleted, .renamed(pure: true), .modified])
        #expect(files[3].previousName == "a.go")
        #expect(files[0].previousName == nil)
        #expect(files[4].isBinary)
        #expect(files[0].additions == 3)
        #expect(files[0].deletions == 2)
        #expect(files[1].additions == 2)
        #expect(files[2].deletions == 1)
        #expect(files[0].fileName == "runner.go")
        #expect(files[0].directory == "provisionerd/")
        #expect(files[3].directory == "")
    }

    @Test("Hunk headers keep their function context and line numbers")
    func hunks() {
        let hunk = parseGitDiff(Self.sample)[0].hunks[0]
        #expect(hunk.context == "func (r *Runner) heartbeat(ctx context.Context) {")
        #expect(hunk.oldStart == 212)
        #expect(hunk.newStart == 212)
        let added = hunk.lines.filter { $0.kind == .addition }.map(\.newNumber)
        #expect(added == [213, 215, 216])
    }

    @Test("A renamed file with changes, and a path listed twice keeps its first entry")
    func renameAndDuplicates() {
        let text = """
        diff --git a/x.go b/y.go
        similarity index 90%
        rename from x.go
        rename to y.go
        --- a/x.go
        +++ b/y.go
        @@ -1 +1 @@
        -a
        +b
        diff --git a/y.go b/y.go
        --- a/y.go
        +++ b/y.go
        @@ -1 +1 @@
        -c
        +d
        """
        let files = parseGitDiff(text)
        #expect(files.count == 1)
        #expect(files[0].change == .renamed(pure: false))
        #expect(files[0].previousName == "x.go")
        #expect(files[0].hunks[0].lines.map(\.text) == ["a", "b"])
    }

    @Test("Quoted paths and paths with spaces")
    func quotedPaths() {
        let text = """
        diff --git "a/caf\\303\\251 menu.txt" "b/caf\\303\\251 menu.txt"
        --- "a/caf\\303\\251 menu.txt"
        +++ "b/caf\\303\\251 menu.txt"
        @@ -1 +1 @@
        -a
        +b
        diff --git a/with space.txt b/with space.txt
        deleted file mode 100644
        Binary files a/with space.txt and /dev/null differ
        """
        let files = parseGitDiff(text)
        #expect(files.map(\.name) == ["café menu.txt", "with space.txt"])
        #expect(files[1].change == .deleted)
    }

    @Test("Text without git headers parses as plain unified diff; empty text gives no files")
    func plainUnified() {
        let text = """
        --- a/main.go
        +++ b/main.go
        @@ -1,2 +1,2 @@
         package main
        -var x = 1
        +var x = 2
        """
        let files = parseGitDiff(text)
        #expect(files.map(\.name) == ["main.go"])
        #expect(files[0].change == .modified)
        #expect(parseGitDiff(nil).isEmpty)
        #expect(parseGitDiff("").isEmpty)
    }

    @Test("Selected lines: one side's numbers, context included (extractDiffContent)")
    func content() {
        let file = parseGitDiff(Self.sample)[0]
        #expect(file.content(startLine: 213, endLine: 215, side: .additions)
            == "\t\tr.updateInterval, \"heartbeat\")\n\tdefer ticker.Stop()\n\tdeadline := time.Now().Add(r.timeout)")
        #expect(file.content(startLine: 213, endLine: 215, side: .deletions)
            == "\t\ttime.Second)\n\tdefer ticker.Stop()\n\ttime.Sleep(50 * time.Millisecond)")
        #expect(file.content(startLine: 900, endLine: 901, side: .additions) == "")
    }

    @Test("Quoted octal paths stop at non octal bytes and at the end")
    func quotedOctalPaths() throws {
        let control = #"""
        diff --git "a/\1.txt" "b/\1.txt"
        rename from "a/\1.txt"
        rename to "b/\1.txt"
        --- "a/\1.txt"
        +++ "b/\1.txt"
        """#
        let controlFile = try #require(parseGitDiff(control).first)
        #expect(Array(controlFile.name.utf8.suffix(5)) == [1, 46, 116, 120, 116])
        let previousName = try #require(controlFile.previousName)
        #expect(Array(previousName.utf8.suffix(5)) == [1, 46, 116, 120, 116])

        let utf8 = #"""
        diff --git "a/\303\244.txt" "b/\303\244.txt"
        --- "a/\303\244.txt"
        +++ "b/\303\244.txt"
        """#
        let utf8File = try #require(parseGitDiff(utf8).first)
        #expect(utf8File.name == "ä.txt")

        let ending = #"""
        diff --git "a/\7" "b/\7"
        --- "a/\7"
        +++ "b/\7"
        """#
        let endingFile = try #require(parseGitDiff(ending).first)
        #expect(Array(endingFile.name.utf8) == [7])
    }
}
