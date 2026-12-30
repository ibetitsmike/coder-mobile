import Foundation
import Markdown
import Testing
@testable import MarkdownKit

private final class MarkdownParseResult: @unchecked Sendable {
    nonisolated(unsafe) var blocks: [MarkdownBlock]?
}

private nonisolated func markupDepth(_ markup: any Markup) -> Int {
    var best = 0
    var stack: [(any Markup, Int)] = [(markup, 0)]
    while let (node, depth) = stack.popLast() {
        let level = depth + ((node is BlockQuote || node is OrderedList || node is UnorderedList
            || node is Emphasis || node is Strong || node is Strikethrough || node is Link || node is Image) ? 1 : 0)
        best = max(best, level)
        for child in node.children { stack.append((child, level)) }
    }
    return best
}

private nonisolated func randomDepths() -> [(depth: Int, delimiters: Int, source: String)] {
    let alphabet = [
        ">", "*", "_", "~", "[", "]", "(", ")", "!", "-", "+", "1", ".", " ", "\t", "\r", "\n",
        "\u{b}", "\u{c}", "x", "- ", "1. ", "> ", "](x)", "    ", "`", "\\",
    ]
    var results: [(depth: Int, delimiters: Int, source: String)] = []
    for seed in 0..<20_000 {
        var generator = SplitMix64(seed: UInt64(seed))
        let count = Int.random(in: 1...60, using: &generator)
        let source = (0..<count).map { _ in alphabet.randomElement(using: &generator)! }.joined()
        let depth = autoreleasepool {
            markupDepth(Document(parsing: source, options: .disableSmartOpts))
        }
        results.append((depth, MarkdownNesting.delimiters(source), source))
    }
    return results
}

@MainActor
@Suite struct MarkdownNestingTests {
    private func sources(_ n: Int) -> [String] {
        let strong = String(repeating: "*", count: 2 * n) + "x" + String(repeating: "*", count: 2 * n)
        let images = String(repeating: "![", count: n) + "x" + String(repeating: "](u)", count: n)
        return [String(repeating: ">", count: n) + " x", strong, nestedEmphasis(n), images, String(repeating: "- ", count: n) + "x", String(repeating: "1. ", count: n) + "x"]
    }

    private func nestedEmphasis(_ n: Int) -> String {
        var source = ""
        for index in 0..<n { source += index.isMultiple(of: 2) ? "*a " : "_b " }
        source += "x"
        for index in stride(from: n - 1, through: 0, by: -1) {
            source += index.isMultiple(of: 2) ? "d*!" : "d_!"
        }
        return source
    }

    private func blockDepth(_ blocks: [MarkdownBlock]) -> Int {
        blocks.map(blockDepth).max() ?? 0
    }

    private func blockDepth(_ block: MarkdownBlock) -> Int {
        switch block {
        case .quote(let children): return 1 + blockDepth(children)
        case .list(_, _, let items): return 1 + (items.flatMap(\.blocks).map(blockDepth).max() ?? 0)
        default: return 0
        }
    }

    private func blockInlines(_ block: MarkdownBlock) -> [MarkdownInline] {
        switch block {
        case .paragraph(let inlines), .heading(_, let inlines): return inlines
        case .quote(let children): return children.flatMap(blockInlines)
        case .list(_, _, let items): return items.flatMap { $0.blocks.flatMap(blockInlines) }
        default: return []
        }
    }

    private func inlineDepth(_ blocks: [MarkdownBlock]) -> Int {
        inlineDepth(blocks.flatMap(blockInlines))
    }

    private func inlineDepth(_ inlines: [MarkdownInline]) -> Int {
        inlines.map(inlineDepth).max() ?? 0
    }

    private func inlineDepth(_ inline: MarkdownInline) -> Int {
        switch inline {
        case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(_, let children):
            return 1 + inlineDepth(children)
        default: return 0
        }
    }

    private func text(_ blocks: [MarkdownBlock]) -> String {
        blocks.map(blockText).joined(separator: " ")
    }

    private func blockText(_ block: MarkdownBlock) -> String {
        switch block {
        case .paragraph(let inlines), .heading(_, let inlines): return inlines.map(inlineText).joined()
        case .code(_, let text): return text
        case .quote(let children): return children.map(blockText).joined(separator: " ")
        case .list(_, _, let items): return items.flatMap(\.blocks).map(blockText).joined(separator: " ")
        default: return ""
        }
    }

    private func inlineText(_ inline: MarkdownInline) -> String {
        switch inline {
        case .text(let text), .code(let text): return text
        case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(_, let children):
            return children.map(inlineText).joined()
        case .image(alt: let alt, source: _): return alt
        case .lineBreak: return " "
        }
    }

    @Test(arguments: [300, 5_000, 20_000])
    func deeplyNestedMarkdownIsBounded(n: Int) {
        for source in sources(n) {
            let blocks = parseMarkdown(source)
            #expect(blockDepth(blocks) <= 9)
            #expect(inlineDepth(blocks) <= 33)
            #expect(text(blocks).contains("x"))
        }
    }

    @Test(arguments: [300, 5_000, 20_000])
    func deeplyNestedStreamsAreBounded(n: Int) {
        for source in sources(n) {
            let parser = MarkdownStreamParser(repair: { text, _ in text })
            let blocks = parser.parse(source, options: MarkdownParseOptions()).blocks
            #expect(blockDepth(blocks) <= 9)
            #expect(inlineDepth(blocks) <= 33)
            #expect(text(blocks).contains("x"))
        }
    }

    @Test func excessiveDelimitersBecomeOneSourceParagraph() {
        let source = String(repeating: ">", count: 60_000)
        let expected: [MarkdownBlock] = [.paragraph([.text(source)])]
        #expect(parseMarkdown(source) == expected)
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        #expect(parser.parse(source, options: MarkdownParseOptions()).blocks == expected)
    }

    @Test func shallowNestingKeepsItsStructure() {
        #expect(blockDepth(parseMarkdown(String(repeating: ">", count: 8) + " x")) == 8)
        #expect(blockDepth(parseMarkdown(String(repeating: ">", count: 9) + " x")) == 8)
        #expect(text(parseMarkdown(String(repeating: ">", count: 9) + " x")).contains("x"))
        #expect(inlineDepth(parseMarkdown(nestedEmphasis(10))) == 10)
        #expect(MarkdownNesting.delimiters("- - x") == 2)
        #expect(MarkdownNesting.delimiters("+ 1. 2) x") == 3)
        #expect(MarkdownNesting.delimiters("a-b 1.5 end. (x) ") == 0)
        #expect(MarkdownNesting.delimiters("* * x") == 2)
    }

    @Test func deepStackMatchesDirectConversion() {
        let source = String(repeating: "paragraph with **bold** and _emphasis_\n\n", count: 200)
        let options = MarkdownParseOptions()
        let direct = MarkdownConverter(source: source, options: options).blocks(
            Document(parsing: source, options: .disableSmartOpts)
        )
        let deep = MarkdownNesting.onDeepStack {
            MarkdownConverter(source: source, options: options).blocks(
                Document(parsing: source, options: .disableSmartOpts)
            )
        }
        #expect(direct == deep)
        #expect(parseMarkdown(source) == direct)
    }

    @Test func deepTitleUsesTheDefault() {
        let source = String(repeating: "*", count: 5_000) + "x" + String(repeating: "*", count: 5_000)
        #expect(thinkingDisclosureDisplay(source, isStreaming: false).title == "Thinking")
    }

    @Test func excessiveDelimitersAfterFinishedBlocksKeepSourceText() {
        let tail = String(repeating: ">", count: 60_000)
        let prefix = "First paragraph\n\nSecond paragraph\n\n"
        let source = "[a]: https://x.y\n\n" + prefix
        let parser = MarkdownStreamParser(repair: { text, _ in text })
        _ = parser.parse(source, options: MarkdownParseOptions())
        let whole = source + tail
        #expect(parser.parse(whole, options: MarkdownParseOptions()).blocks == [.paragraph([.text(whole)])])

        let plainParser = MarkdownStreamParser(repair: { text, _ in text })
        #expect(plainParser.parse(prefix, options: MarkdownParseOptions()).blocks == [
            .paragraph([.text("First paragraph")]),
            .paragraph([.text("Second paragraph")]),
        ])
        let blocks = plainParser.parse(prefix + tail, options: MarkdownParseOptions()).blocks
        #expect(text(blocks).contains("First paragraph"))
        #expect(text(blocks).contains("Second paragraph"))
        #expect(text(blocks).contains(tail))
    }

    @Test func deepQuotesKeepHTMLBlocks() {
        let source = String(repeating: ">", count: 9) + " <div>important text</div>"
        #expect(text(parseMarkdown(source)).contains("<div>important text</div>"))
    }

    @Test func deepQuotesKeepInlineFragments() {
        let source = String(repeating: ">", count: 9) + " don\\'t *stop* a<b>c</b>"
        #expect(text(parseMarkdown(source)) == "don't stop a<b>c</b>")
    }

    @Test func deepListsKeepEveryRemainingLevel() {
        let source = (1...11).map { level in
            String(repeating: "  ", count: level - 1) + "- Level \(level)"
        }.joined(separator: "\n")
        #expect(text(parseMarkdown(source)).hasSuffix("Level 9 Level 10 Level 11"))
    }

    @Test func listMarkersUseCmarkWhitespaceAndEnd() {
        #expect(MarkdownNesting.delimiters("-\r") == 1)
        #expect(MarkdownNesting.delimiters("+\r\n") == 1)
        #expect(MarkdownNesting.delimiters("1.\u{b}") == 1)
        #expect(MarkdownNesting.delimiters("1)\u{c}") == 1)
        #expect(MarkdownNesting.delimiters("-") == 1)
        #expect(MarkdownNesting.delimiters("- -") == 2)
    }

    @Test(arguments: [
        ("-", "\r"), ("-", "\r\n"), ("-", "\n"),
        ("+", "\r"), ("+", "\r\n"), ("+", "\n"),
        ("1.", "\r"), ("1.", "\r\n"), ("1.", "\n"),
        ("1)", "\r"), ("1)", "\r\n"), ("1)", "\n"),
    ] as [(String, String)])
    func nestedListsParseOnASmallStack(marker: String, lineEnd: String) {
        let width = marker.count + 1
        let source = (0..<300).map { level in
            String(repeating: " ", count: level * width) + marker + lineEnd
        }.joined() + String(repeating: " ", count: 300 * width) + "x"
        #expect(MarkdownNesting.delimiters(source) >= 300)
        let result = MarkdownParseResult(), semaphore = DispatchSemaphore(value: 0)
        let thread = Thread {
            result.blocks = parseMarkdown(source)
            semaphore.signal()
        }
        thread.stackSize = 1 << 20
        thread.start()
        semaphore.wait()
        #expect(text(result.blocks ?? []).contains("x"))
    }

    @Test func quoteRunsAreBounded() {
        let excessive = String(repeating: ">", count: 1_001) + "x"
        #expect(parseMarkdown(excessive) == [.paragraph([.text(excessive)])])
        let quoted = String(repeating: ">", count: 1_000) + "x"
        #expect(blockDepth(parseMarkdown(quoted)) == 8)
    }

    @Test func randomMarkdownDepthIsBoundedByDelimiters() {
        let results = MarkdownNesting.onDeepStack { randomDepths() }
        let failures = results.filter { $0.depth > $0.delimiters }
        #expect(failures.isEmpty, "\(failures.first?.source.debugDescription ?? "")")
    }
}
