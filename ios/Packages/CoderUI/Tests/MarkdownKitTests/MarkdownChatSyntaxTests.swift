import Markdown
import Testing
@testable import MarkdownKit

/// `chatMarkdown.ts`: only ~~double tildes~~ strike text, and an ordered
/// list keeps the numbers it was written with when they skip.
@MainActor
struct MarkdownChatSyntaxTests {
    @Test("Single tildes stay literal text", arguments: [
        "Each step takes ~5 min, so 10~15 min total.",
        "~x~",
        "a ~b~ c ~d~ e",
        "~a, b~~c~",
    ])
    func singleTildesStayLiteral(text: String) {
        #expect(parseMarkdown(text) == [.paragraph([.text(text)])])
    }

    @Test func doubleTildesStillStrike() {
        #expect(parseMarkdown("~~gone~~ and ~x~") == [.paragraph([.strikethrough([.text("gone")]), .text(" and ~x~")])])
        #expect(parseMarkdown("~~a ~b~ c~~") == [.paragraph([.strikethrough([.text("a ~b~ c")])])])
        #expect(parseMarkdown("~a ~~b~~ c~") == [.paragraph([.text("~a "), .strikethrough([.text("b")]), .text(" c~")])])
    }

    @Test func aSingleTildeSpanKeepsItsChildren() {
        #expect(parseMarkdown("~see [docs](https://coder.com) and `x`~") == [.paragraph([
            .text("~see "), .link(destination: "https://coder.com", children: [.text("docs")]), .text(" and "), .code("x"), .text("~"),
        ])])
        #expect(parseMarkdown("~*e*~ [~l~](u)") == [.paragraph([
            .text("~"), .emphasis([.text("e")]), .text("~ "), .link(destination: "u", children: [.text("~l~")]),
        ])])
    }

    /// Source columns count UTF-8 bytes, so multi-byte text before the tilde
    /// must not shift where the delimiter is read.
    @Test func multiByteTextBeforeATilde() {
        #expect(parseMarkdown("  é🙂 ~a~ b ~~c~~") == [.paragraph([.text("é🙂 ~a~ b "), .strikethrough([.text("c")])])])
        #expect(parseMarkdown("> - 🙂 ~5 min~") == [.quote([.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("🙂 ~5 min~")])]),
        ])])])
        let table = parseMarkdown("| a | b |\n| - | - |\n| x ~5 min, 10~ y | é ~~z~~ |")
        #expect(table == [.table(MarkdownTable(
            alignments: [.none, .none],
            header: [[.text("a")], [.text("b")]],
            rows: [[[.text("x ~5 min, 10~ y")], [.text("é "), .strikethrough([.text("z")])]]]
        ))])
    }

    /// cmark gives a span that crosses a line break no source range.
    @Test func aSpanAcrossALineBreak() {
        let lines = MarkdownParseOptions(preservesSoftBreaks: true)
        #expect(parseMarkdown("~5 min\nthen 10~15", options: lines) == [.paragraph([.text("~5 min"), .lineBreak, .text("then 10~15")])])
        #expect(parseMarkdown("Does it take ~5 min?\nOr 10~15?", options: lines) == [.paragraph([
            .text("Does it take ~5 min?"), .lineBreak, .text("Or 10~15?"),
        ])])
        #expect(parseMarkdown("x\nab é~c\nd~ e\nf ~g~") == [.paragraph([.text("x ab é~c d~ e f ~g~")])])
        #expect(parseMarkdown("a ~~b\nc~~ d") == [.paragraph([.text("a "), .strikethrough([.text("b c")]), .text(" d")])])
    }

    @Test("Written numbers that skip are kept", arguments: [
        ("1. First\n3. Third\n4. Fourth", [1, 3, 4]),
        ("2) a\n5) b", [2, 5]),
        ("1. a\n\n3. b\n\n2. c", [1, 3, 2]),
        ("> 1. a\n> 3. b", [1, 3]),
        ("- x\n\n  10. a\n  12. b", [10, 12]),
        ("1. a\n1. b\n1. c", [nil, nil, nil]),
        ("3. a\n4. b\n5. c", [nil, nil, nil]),
        ("7. only", [nil]),
    ])
    func writtenNumbers(text: String, numbers: [Int?]) {
        #expect(orderedListNumbers(parseMarkdown(text)) == numbers)
    }

    @Test func unorderedListsHaveNoNumbers() {
        #expect(parseMarkdown("- a\n- b") == [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("a")])]),
            MarkdownListItem(blocks: [.paragraph([.text("b")])]),
        ])])
    }

    /// The streaming tail is parsed on its own, so its source positions
    /// count from the tail, not from the message.
    @Test func aStreamingTailReadsItsOwnSource() {
        let text = "é first 🙂 block\n\nnext é🙂 ~5 min, so 10~15 ~~old~~\n\n1. a\n3. b"
        #expect(MarkdownStreamBlocksTests.mismatches(in: text).isEmpty)
        let parser = MarkdownStreamParser()
        var blocks: [MarkdownBlock] = []
        var prefix = ""
        for character in text {
            prefix.append(character)
            blocks = parser.parse(prefix, options: MarkdownParseOptions()).blocks
        }
        #expect(parser.finishedLength >= "é first 🙂 block\n\n".utf8.count)
        #expect(blocks.dropFirst().first == .paragraph([.text("next é🙂 ~5 min, so 10~15 "), .strikethrough([.text("old")])]))
        #expect(orderedListNumbers(blocks) == [1, 3])
    }

    /// Converting the tree, not parsing it: cmark's own strikethrough pass is
    /// the same as before. About 43 ms for the 900-line text in debug on an
    /// M-series Mac, most of it the autolink scan that any 50k text gets.
    /// The guard is the growth, not a race against the same text with
    /// dashes: four times the tildes must cost about four times as much, and a
    /// per-span rescan of the text would cost sixteen. Each side is the
    /// fastest of several runs, so a busy host slows both and fails neither.
    @Test func manyTildesConvertAsFastAsNone() {
        let line = "Each step 🙂 takes ~5 min, so 10~15 min. ~~old~~ ~x~ and ~y~\n"
        let clock = ContinuousClock()
        func fastest(_ text: String) -> Duration {
            let document = Document(parsing: text, options: .disableSmartOpts)
            return (0..<5).map { _ in
                clock.measure { _ = MarkdownConverter(source: text, options: MarkdownParseOptions()).blocks(document) }
            }.min()!
        }
        let small = String(repeating: line, count: 225)
        let large = String(repeating: line, count: 900)
        #expect(large.utf16.count >= 50_000)
        let withSmall = fastest(small)
        let withLarge = fastest(large)
        let withDashes = fastest(large.replacingOccurrences(of: "~", with: "-"))
        #expect(withLarge < withSmall * 8 + .milliseconds(5), "\(withLarge) vs \(withSmall) for a quarter of the text")
        #expect(withLarge < withDashes * 3 + .milliseconds(10), "\(withLarge) vs \(withDashes) with dashes")
        #if DEBUG
        #expect(withLarge < .milliseconds(250), "\(withLarge)")
        #endif
    }
}

private func orderedListNumbers(_ blocks: [MarkdownBlock]) -> [Int?]? {
    for block in blocks {
        switch block {
        case .list(true, _, let items): return items.map(\.number)
        case .list(false, _, let items):
            if let numbers = orderedListNumbers(items.flatMap(\.blocks)) { return numbers }
        case .quote(let inner):
            if let numbers = orderedListNumbers(inner) { return numbers }
        default: continue
        }
    }
    return nil
}
