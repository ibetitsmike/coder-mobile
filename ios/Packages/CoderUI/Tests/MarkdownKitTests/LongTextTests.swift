import Testing
@testable import MarkdownKit

@MainActor
struct LongTextTests {
    private func plain(_ inlines: [MarkdownInline]) -> String {
        inlines.map { inline in
            switch inline {
            case .text(let text), .code(let text): text
            case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(_, let children): plain(children)
            case .image(let alt, _): alt
            case .lineBreak: "\n"
            }
        }.joined()
    }

    private func text(_ block: MarkdownBlock?) -> String {
        switch block {
        case .paragraph(let inlines), .heading(_, let inlines): plain(inlines)
        default: ""
        }
    }

    private func links(_ inlines: [MarkdownInline]) -> Int {
        inlines.count { if case .link = $0 { true } else { false } }
    }

    @Test func shortTextsStayAsTheyAre() {
        for text in ["", "a\n", String(repeating: "a", count: 64_000), String(repeating: "\n", count: 9_999)] {
            let long = LongText(text, limit: .code)
            #expect(long.shown == text && !long.isCut)
        }
    }

    @Test func aLongTextEndsWithALineOrSoonAfterTheLimit() {
        let line = String(repeating: "a", count: 99)
        let lines = LongText(String(repeating: line + "\n", count: 900), limit: .code)
        #expect(lines.shown.hasSuffix(line) && lines.shown.count == 64_099 && lines.isCut)
        let windows = LongText(String(repeating: line + "\r\n", count: 900), limit: .code)
        #expect(windows.shown.hasSuffix(line) && windows.isCut)
        #expect(LongText(String(repeating: "a", count: 200_000), limit: .message).shown.count == 102_000)
        // The UTF-16 units of one character stay together.
        let emoji = LongText("a" + String(repeating: "\u{1F600}", count: 100_000), limit: .message).shown
        #expect(emoji.utf16.count == 101_999 && emoji.hasSuffix("\u{1F600}"))
    }

    @Test func aTextHasAtMostTenThousandLines() {
        let long = LongText(String(repeating: "a\n", count: 12_000), limit: .code)
        #expect(long.shown.split(separator: "\n").count == 10_000 && long.isCut)
        #expect(!LongText(String(repeating: "a\n", count: 10_000) + "\n \n", limit: .code).isCut)
    }

    @Test func thePlaceWhereATextEndsDoesNotMove() {
        let whole = String(repeating: "Some words in a line\n", count: 6_000)
        let end = LongText(whole, limit: .message).shown
        for count in stride(from: 100_100, to: whole.count, by: 4_321) {
            #expect(LongText(String(whole.prefix(count)), limit: .message).shown == end)
        }
    }

    @Test func theEndOfAVeryLargeMessageShowsAsItWasWritten() {
        let many = String(repeating: "**a**\n\n", count: 1_200)
        let blocks = parseMarkdown(many)
        #expect(blocks.count == 1_001)
        #expect(blocks[999] == .paragraph([.strong([.text("a")])]))
        #expect(text(blocks.last) == String(repeating: "**a**\n\n", count: 200).trimmingTrailingWhitespace)
        // One block that is too large shows as it was written from its start.
        let list = String(repeating: "- [x] a\n", count: 1_200).trimmingTrailingWhitespace
        #expect(parseMarkdown("# Title\n\n" + list).map(text) == ["Title", list])
        #expect(text(parseMarkdown(many + "`a\u{202E}b`").last).hasSuffix("`a\u{FFFD}b`"))
    }

    @Test func aCodeBlockCountsAsFour() {
        let blocks = parseMarkdown(String(repeating: "```\na\n```\n", count: 600))
        #expect(blocks.count == 501)
        #expect(blocks[499] == .code(language: nil, text: "a"))
        #expect(text(blocks.last).hasPrefix("```\na\n```"))
    }

    @Test func linksAfterTheFirstFiveHundredArePlainText() {
        for (link, shown) in [("https://a.example/b ", "https://a.example/b "), ("[b](https://a.example) ", "b ")] {
            let blocks = parseMarkdown(String(repeating: link, count: 600))
            guard blocks.count == 1, case .paragraph(let inlines) = blocks[0] else { Issue.record("no paragraph"); return }
            #expect(links(inlines) == 500)
            #expect(plain(inlines) == String(repeating: shown, count: 600).trimmingTrailingWhitespace)
        }
    }

    @Test func aVeryLargeAnswerKeepsItsBlocksAndAllOfItsTextWhileItArrives() {
        for piece in ["**a**\n\n", "- a\n", "[a](https://a.example)\n\n"] {
            let whole = String(repeating: piece, count: 2_500)
            let parser = MarkdownStreamParser(repair: { text, _ in text })
            var blocks: [MarkdownBlock] = []
            var before = 0
            for end in Array(stride(from: 0, to: whole.count, by: 700)) + [whole.count] {
                blocks = parser.parse(String(whole.prefix(end)), options: MarkdownParseOptions()).blocks
                #expect(blocks.count >= before || piece == "- a\n")
                before = blocks.count
            }
            #expect(blocks.count == parseMarkdown(whole).count)
            #expect(text(blocks.last) == text(parseMarkdown(whole).last))
        }
    }
}
