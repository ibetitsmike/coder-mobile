import Foundation
import Testing
@testable import MarkdownKit

@MainActor
struct MarkdownRepairTests {
    private static func blocks(_ text: String) -> [MarkdownBlock] {
        MarkdownStreamParser().parse(text, options: MarkdownParseOptions()).blocks
    }

    @Test func anOpenEndRendersAsItWillWhenItCloses() {
        #expect(Self.blocks("a **bold") == [.paragraph([.text("a "), .strong([.text("bold")])])])
        #expect(Self.blocks("a *lean") == [.paragraph([.text("a "), .emphasis([.text("lean")])])])
        #expect(Self.blocks("a ~~gone") == [.paragraph([.text("a "), .strikethrough([.text("gone")])])])
        #expect(Self.blocks("run `make") == [.paragraph([.text("run "), .code("make")])])
        #expect(Self.blocks("one\n\n- two\n- **three") == [
            .paragraph([.text("one")]),
            .list(ordered: false, start: 1, items: [
                MarkdownListItem(blocks: [.paragraph([.text("two")])]),
                MarkdownListItem(blocks: [.paragraph([.strong([.text("three")])])]),
            ]),
        ])
    }

    @Test func aPartialLinkShowsItsLabelAndDoesNotOpen() {
        for text in ["see [the docs](https://coder.com/do", "see [the docs]("] {
            guard case .paragraph(let inlines)? = Self.blocks(text).first else { Issue.record("no paragraph"); return }
            let run = render(inlines, context: InlineContext(), size: 14)
            #expect(String(run.characters) == "see the docs")
            #expect(run.runs.allSatisfy { $0.link == nil })
        }
        #expect(Self.blocks("![chart](https://coder.com/a.p").isEmpty)
    }

    @Test(arguments: [
        "```swift\nlet a = \"**b\" // [x](\n",
        "~~~\na~b **c\n",
        "~~~\na~b **c\n~~~\n\n    let x = \"**a~b\n\n    [y](",
    ])
    func codeStaysAsItIs(code: String) {
        let parser = MarkdownStreamParser()
        for end in code.indices {
            let prefix = String(code[...end])
            let parsed = parser.parse(prefix, options: MarkdownParseOptions())
            #expect(parsed.blocks == parseMarkdown(prefix), "\(prefix)")
        }
    }

    @Test func textAroundCodeIsRepaired() {
        #expect(Self.blocks("20~25 **a**\n\n    b~c\n\nthen **d") == [
            .paragraph([.text("20~25 "), .strong([.text("a")])]),
            .code(language: nil, text: "b~c"),
            .paragraph([.text("then "), .strong([.text("d")])]),
        ])
    }

    /// Finished blocks keep the escapes they had while they grew, and only
    /// the end of the text is closed. The first text follows
    /// MarkdownRepairTest on Android, whose code line remend changes.
    @Test(arguments: [
        "- >10 requests\n- >= 5 errors\n\nNext **20~25** and 30~35.\n\n```\na~b\n```\n\n1. > 3 more\n\nLast\n\nMore",
        "See [docs] and 20~25.\n\nA **bold** word\n\n[docs]: https://coder.com\n\n- >10 *more*\n\nend `code` here",
    ])
    func everyPrefixMatchesTheParseOfTheRepairedText(text: String) {
        let parser = MarkdownStreamParser()
        for end in text.indices {
            let prefix = String(text[...end])
            let full = parseMarkdown(MarkdownRepair.shared(prefix, finished: false))
            #expect(parser.parse(prefix, options: MarkdownParseOptions()).blocks == full, "\(prefix)")
        }
    }

    @Test func aTextOverTheLimitStaysAsItIs() {
        let text = "**" + String(repeating: "a", count: MarkdownRepair.limit)
        #expect(MarkdownRepair.shared(text, finished: false) == text)
    }

    /// What remend gets as still open: the last item, paragraph or table row.
    @Test(arguments: [
        ("- a **x\n- **b", "- a **x\n", "- **b"),
        ("1. a\n\n   b\n\n   *c\nd", "1. a\n\n   b\n\n", "   *c\nd"),
        ("> a\n>\n> - b\n> - `c", "> a\n>\n> - b\n", "> - `c"),
        ("| a | b |\n|---|---|\n| *c | d |\n| **e", "| a | b |\n|---|---|\n| *c | d |\n", "| **e"),
        // A list marker inside a fence starts no item.
        ("- a\n- b\n  ```\n  - c\n  - **d", "- a\n- b\n", "  ```\n  - c\n  - **d"),
        // The dash may start an item or underline "a".
        ("- b\n- a\n-", nil, "- b\n- a\n-"),
        ("one *two\nthree", nil, "one *two\nthree"),
    ])
    func onlyTheLastPartIsOpen(text: String, finished: String?, open: String) {
        var calls: [(text: String, finished: Bool)] = []
        let parser = MarkdownStreamParser { calls.append(($0, $1)); return $0 }
        _ = parser.parse(text, options: MarkdownParseOptions())
        #expect(calls.filter(\.finished).map(\.text) == [finished].compactMap { $0 })
        #expect(calls.filter { !$0.finished }.map(\.text) == [open])
    }

    @Test func anEarlierItemDoesNotChangeTheLast() {
        let list = String(repeating: "* 5 < 6 costs $5 or a*b\n", count: 400)
        let last = Self.blocks(list + "* **bold")
        guard case .list(_, _, let items)? = last.last else { Issue.record("no list"); return }
        #expect(items.last?.blocks == [.paragraph([.strong([.text("bold")])])])
    }

    /// From real texts: a repair of the whole block adds the mark at its end.
    @Test(arguments: [
        ("| name | rule |\n|---|---|\n| `code` | the set [A-Za-z0-9-._~]. |\n| ", "_"),
        ("- two stars ** or a link\n- [PR 192, P58] ", "**"),
    ])
    func aMarkInAnEarlierPartAddsNothing(text: String, mark: String) {
        #expect(MarkdownRepair.shared(text, finished: false).hasSuffix(mark))
        #expect(Self.blocks(text) == parseMarkdown(text))
    }

    @Test(arguments: [
        String(repeating: "a*", count: 4096), String(repeating: "_a_ b ", count: 1024), "$x " + String(repeating: "*a* b ", count: 1024),
        "(" + String(repeating: "a _b ", count: 1024), "> a" + String(repeating: "\n", count: 4096) + "b", String(repeating: "</a ", count: 4096),
    ])
    func aTextThatTakesRemendLongStaysAsItIs(text: String) {
        #expect(MarkdownRepair.cost(text, finished: false) > MarkdownRepair.maxCost)
        #expect(MarkdownRepair.shared(text, finished: false) == text)
    }

    @Test func aLongParagraphIsStillRepaired() {
        let text = String(repeating: "Some **bold** and *soft* text with `code` and [a](http://b.c). ", count: 200) + "**end"
        #expect(MarkdownRepair.shared(text, finished: false) == text + "**")
    }
}
