import Foundation
import Markdown
import Testing
@testable import MarkdownKit

/// The streaming parser gives the full parse of every revealed prefix while
/// it parses only the blocks that can still change.
@MainActor
struct MarkdownStreamBlocksTests {
    /// The answer of `Debug-SmoothStream`.
    nonisolated static let harnessAnswer = """
        ## How a job reaches a provisioner

        Each provisioner daemon opens a stream to coderd and asks for work. coderd \
        answers with the oldest pending job whose tags the daemon covers. 🚀

        1. The daemon calls `AcquireJob` with its organization and tags.
        2. coderd runs `AcquireProvisionerJob`, which locks one row.
        3. The job moves to running, and the daemon streams logs back.

        ```sql
        UPDATE provisioner_jobs
        SET started_at = @started_at, worker_id = @worker_id
        WHERE id = (
            SELECT id FROM provisioner_jobs AS potential_job
            WHERE potential_job.started_at IS NULL
              AND potential_job.organization_id = @organization_id
            ORDER BY potential_job.created_at
            FOR UPDATE SKIP LOCKED
            LIMIT 1
        )
        RETURNING *;
        ```

        `FOR UPDATE SKIP LOCKED` is what lets many daemons poll at once: a row one \
        daemon holds is invisible to the others, so no two daemons start the same \
        job and nobody waits on a lock.

        ### Canceled and stale jobs

        A canceled job keeps its row but gets `canceled_at`. The acquire query skips \
        it, and a daemon that already runs it sees the cancel on its next heartbeat. \
        Jobs whose daemon disappears are marked failed by the stale job detector \
        after a few minutes without updates.

        - Pending jobs wait in `created_at` order.
        - Tags decide which daemons can take a job.
        - A daemon takes one job at a time.

        That is the whole queue: one table, one locking query, and heartbeats.
        """

    /// Shapes whose blocks change as a line grows. The first three break a
    /// rule that treats every block but the last as finished.
    nonisolated static let edgeCases = [
        "para one\n#x continues\n\nnext",
        "1. one\n2. two\n\n3. three\npara",
        "| a | b |\n| - | - |\n| 1 | 2 |\n\ntext",
        "para\n# heading\nafter",
        "para\n---\n\nmore",
        "para\n===\nx",
        "para\n* * *\nx",
        "- a\n- b\n\n  still b\n\n- c\n\nout",
        "- a\n\n      indented code in item\n\nb",
        "para\n  1. nested\n2. top",
        "1) x\n2) y\n\n- z",
        "> quote\nlazy\n\n> again\n\nafter",
        "intro\na | b\n--|--\n1|2",
        "```sql\nselect 1;\n\n\nselect 2;\n```\n\nafter",
        "~~~\ncode\n~~~~\nafter",
        "````mermaid\nA\n```\nB\n````\n\nend",
        "<details>\n<summary>x</summary>\n\nbody\n\n</details>\n\nend",
        "text\n    not code\n\n    code\n\nafter",
        "a  \nb\\\nc\n\nd",
        "\tTab start\n\n\t\tcode",
        "a\r\nb\r\n\r\n# c\r\nd\r\n\r\ne",
        "a\rb\r\r# c\rd\r\re",
        "emoji 🚀 first\n\n## Ünïcode heading\n\nlast",
    ]

    /// Every prefix, one character per frame as the reveal grows it.
    static func mismatches(in text: String, options: MarkdownParseOptions = MarkdownParseOptions()) -> [String] {
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        var prefix = ""
        var mismatches: [String] = []
        for character in text {
            prefix.append(character)
            let streamed = parser.parse(prefix, options: options)
            let full = fullParse(prefix, options: options)
            if streamed.blocks != full.blocks || streamed.endsInOpenFence != full.endsInOpenFence {
                mismatches.append(prefix)
            }
        }
        return mismatches
    }

    @Test func everyPrefixOfTheHarnessAnswerMatchesTheFullParse() {
        #expect(Self.mismatches(in: Self.harnessAnswer).isEmpty)
        #expect(Self.mismatches(in: Self.harnessAnswer, options: MarkdownParseOptions(preservesSoftBreaks: true)).isEmpty)
    }

    @Test(arguments: edgeCases)
    func everyPrefixOfAnEdgeCaseMatchesTheFullParse(text: String) {
        #expect(Self.mismatches(in: text).isEmpty)
    }

    @Test func everyPrefixOfSeededRandomDocumentsMatchesTheFullParse() {
        #expect(Self.randomCorpusMismatches(documents: 500, seed: 84).isEmpty)
    }

    /// `MARKDOWN_STREAM_FUZZ_DOCUMENTS=10000` runs a larger corpus, and
    /// `MARKDOWN_STREAM_FILES` (paths split by ":") checks local texts.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MARKDOWN_STREAM_FUZZ_DOCUMENTS"] != nil
        || ProcessInfo.processInfo.environment["MARKDOWN_STREAM_FILES"] != nil))
    func largerCorpusMatchesTheFullParse() throws {
        let environment = ProcessInfo.processInfo.environment
        let documents = Int(environment["MARKDOWN_STREAM_FUZZ_DOCUMENTS"] ?? "") ?? 0
        let random = Self.randomCorpusMismatches(documents: documents, seed: UInt64(Date().timeIntervalSince1970))
        print("MARKDOWN_STREAM_FUZZ documents=\(documents) mismatches=\(random.count)")
        #expect(random.isEmpty)
        for path in (environment["MARKDOWN_STREAM_FILES"] ?? "").split(separator: ":") {
            let text = try String(contentsOfFile: String(path), encoding: .utf8)
            let parser = MarkdownStreamParser(repair: { text, _ in text })
            var prefix = ""
            var wholeTextFrames = 0
            for character in text {
                prefix.append(character)
                _ = parser.parse(prefix, options: MarkdownParseOptions())
                if parser.parsesWholeText { wholeTextFrames += 1 }
            }
            let mismatches = Self.mismatches(in: text)
            print("MARKDOWN_STREAM_FILE \(path.split(separator: "/").last ?? "") chars=\(text.count) mismatches=\(mismatches.count) wholeTextFrames=\(wholeTextFrames)")
            #expect(mismatches.isEmpty)
        }
    }

    static func randomCorpusMismatches(documents: Int, seed: UInt64) -> [String] {
        let lines = [
            "para text", "more words here", "# h", "#", "#x", "## sub", "- item", "* item", "1. one", "2. two", "3)",
            "  indented", "    code", "> q", ">", "```", "```sql", "~~~", "| a | b |", "|---|---|", "--|--", "| 1 | 2 |",
            "---", "===", "* * *", "<div>", "</div>", "<!-- c -->", "", "", "", "  - nested", "     deep", "\tTab",
            "a | b", "**bold", "text**", "`code`", "[link](u)", "1.", "-", "+ plus", ">> deep q", "> - q item", "- > item q",
        ]
        var generator = SplitMix64(seed: seed)
        var mismatches: [String] = []
        for _ in 0..<documents {
            let count = Int.random(in: 3...14, using: &generator)
            let text = (0..<count).map { _ in lines.randomElement(using: &generator)! }.joined(separator: "\n")
            mismatches += Self.mismatches(in: text)
        }
        return mismatches
    }

    @Test func aDefinitionThatArrivesLaterResolvesTheEarlierBlock() {
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        let before = "see [docs] here\n\nmore\n\n"
        #expect(parser.parse(before, options: MarkdownParseOptions()).blocks == parseMarkdown(before))
        let after = before + "[docs]: https://coder.com\n\nend"
        #expect(parser.parse(after, options: MarkdownParseOptions()).blocks == parseMarkdown(after))
        #expect(parseMarkdown(after).first == .paragraph([.text("see "), .link(destination: "https://coder.com", children: [.text("docs")]), .text(" here")]))
    }

    @Test(arguments: ["note[^1]\n\nmore\n\n[^1]: https://coder.com\n", "see [docs]\n\n[docs]: /u\n\nend", "```go\nm[k]: v\n```\n\npara\n\nnext"])
    func textWithADefinitionMarkerParsesWhole(text: String) {
        #expect(Self.mismatches(in: text).isEmpty)
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        _ = parser.parse(text, options: MarkdownParseOptions())
        #expect(parser.parsesWholeText)
        _ = parser.parse(text + "\n\nmore", options: MarkdownParseOptions())
        #expect(parser.parsesWholeText)
        _ = parser.parse("fresh text\n\nnext", options: MarkdownParseOptions())
        #expect(!parser.parsesWholeText)
    }

    @Test func aTextThatDoesNotExtendThePreviousOneParsesAgain() {
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        let options = MarkdownParseOptions()
        _ = parser.parse("# One\n\nfirst para\n\nsecond", options: options)
        for text in ["# Two\n\nfirst para\n\nsecond", "# One\n\nfirst", "", "# One\n\nfirst para\n\nsecond"] {
            #expect(parser.parse(text, options: options).blocks == parseMarkdown(text, options: options))
        }
        let soft = MarkdownParseOptions(preservesSoftBreaks: true)
        #expect(parser.parse("a\nb\n\nc", options: options).blocks == parseMarkdown("a\nb\n\nc", options: options))
        #expect(parser.parse("a\nb\n\nc", options: soft).blocks == parseMarkdown("a\nb\n\nc", options: soft))
    }

    /// Each frame parses the last finished block's successor onward: at most
    /// the block that is still growing plus the line after it.
    @Test func eachFrameParsesOnlyTheGrowingBlocks() {
        let text = String(repeating: Self.harnessAnswer + "\n\n", count: 3)
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        var prefix = ""
        var largestTail = 0
        for character in text {
            prefix.append(character)
            _ = parser.parse(prefix, options: MarkdownParseOptions())
            largestTail = max(largestTail, prefix.utf8.count - parser.finishedLength)
        }
        let largestBlock = text.components(separatedBy: "\n\n").map(\.utf8.count).max() ?? 0
        #expect(largestTail <= largestBlock * 2 + 2)
    }
}

func fullParse(_ source: String, options: MarkdownParseOptions = MarkdownParseOptions()) -> (blocks: [MarkdownBlock], endsInOpenFence: Bool) {
    (parseMarkdown(source, options: options), endsInOpenFence(Document(parsing: source, options: .disableSmartOpts), source: source))
}

/// A seeded generator, so a failing random document repeats.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
