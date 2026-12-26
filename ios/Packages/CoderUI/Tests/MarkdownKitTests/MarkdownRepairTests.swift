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

    @Test func codeStaysAsItIs() {
        let code = "```swift\nlet a = \"**b\" // [x](\n"
        let parsed = MarkdownStreamParser().parse(code, options: MarkdownParseOptions())
        #expect(parsed.blocks == parseMarkdown(code))
        #expect(parsed.endsInOpenFence)
    }

    /// Finished blocks keep the escapes they had while they grew, and only
    /// the end of the text is closed. The first text is the one of
    /// MarkdownRepairTest on Android.
    @Test(arguments: [
        "- >10 requests\n- >= 5 errors\n\nNext **20~25** and 30~35.\n\n```\n- >10 a~b\n```\n\n1. > 3 more\n\nLast\n\nMore",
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
}
