import Testing
@testable import MarkdownKit

@Test func paragraphWithInlineStyles() {
    let blocks = parseMarkdown("Hello **world** and *soft* and `c0de` and [Coder](https://coder.com) end")
    #expect(blocks == [
        .paragraph([
            .text("Hello "),
            .strong([.text("world")]),
            .text(" and "),
            .emphasis([.text("soft")]),
            .text(" and "),
            .code("c0de"),
            .text(" and "),
            .link(destination: "https://coder.com", children: [.text("Coder")]),
            .text(" end"),
        ])
    ])
}

@Test func softBreakBecomesSpaceByDefault() {
    let blocks = parseMarkdown("line one\nline two")
    #expect(blocks == [.paragraph([.text("line one line two")])])
}

@Test func softBreakPreservedAsLineBreak() {
    let options = MarkdownParseOptions(preservesSoftBreaks: true)
    let blocks = parseMarkdown("line one\nline two", options: options)
    #expect(blocks == [.paragraph([.text("line one"), .lineBreak, .text("line two")])])
}

@Test func hardBreakBecomesLineBreak() {
    let blocks = parseMarkdown("line one  \nline two")
    #expect(blocks == [.paragraph([.text("line one"), .lineBreak, .text("line two")])])
}

@Test func headingLevels() {
    let blocks = parseMarkdown("# One\n\n## Two\n\n### Three")
    #expect(blocks == [
        .heading(level: 1, [.text("One")]),
        .heading(level: 2, [.text("Two")]),
        .heading(level: 3, [.text("Three")]),
    ])
}

@Test func fencedCodeWithLanguage() {
    let blocks = parseMarkdown("```swift\nlet x = 1\n```")
    #expect(blocks == [.code(language: "swift", text: "let x = 1")])
}

@Test func fencedCodeWithoutLanguage() {
    let blocks = parseMarkdown("```\nplain\n```")
    #expect(blocks == [.code(language: nil, text: "plain")])
}

@Test func indentedCodeHasNoLanguage() {
    let blocks = parseMarkdown("    indented")
    #expect(blocks == [.code(language: nil, text: "indented")])
}

@Test func orderedListWithNestedUnorderedList() {
    let blocks = parseMarkdown("3. first\n   - inner\n")
    #expect(blocks == [
        .list(ordered: true, start: 3, items: [
            MarkdownListItem(blocks: [
                .paragraph([.text("first")]),
                .list(ordered: false, start: 1, items: [
                    MarkdownListItem(blocks: [.paragraph([.text("inner")])]),
                ]),
            ]),
        ])
    ])
}

@Test func unorderedListStartIsOne() {
    let blocks = parseMarkdown("- a\n- b")
    #expect(blocks == [.list(ordered: false, start: 1, items: [
        MarkdownListItem(blocks: [.paragraph([.text("a")])]),
        MarkdownListItem(blocks: [.paragraph([.text("b")])]),
    ])])
}

@Test func taskListCheckboxes() {
    let blocks = parseMarkdown("- [x] done\n- [ ] todo")
    #expect(blocks == [.list(ordered: false, start: 1, items: [
        MarkdownListItem(checkbox: true, blocks: [.paragraph([.text("done")])]),
        MarkdownListItem(checkbox: false, blocks: [.paragraph([.text("todo")])]),
    ])])
}

@Test func blockQuote() {
    let blocks = parseMarkdown("> quoted text\n>\n> second")
    #expect(blocks == [
        .quote([.paragraph([.text("quoted text")]), .paragraph([.text("second")])])
    ])
}

@Test func gfmTableWithAlignments() {
    let blocks = parseMarkdown("""
    | A | B | C |
    | :- | :-: | -: |
    | 1 | 2 | 3 |
    """)
    #expect(blocks == [
        .table(MarkdownTable(
            alignments: [.leading, .center, .trailing],
            header: [[.text("A")], [.text("B")], [.text("C")]],
            rows: [[[.text("1")], [.text("2")], [.text("3")]]]
        ))
    ])
}

@Test func tableWithoutAlignments() {
    let blocks = parseMarkdown("""
    | A |
    | --- |
    | 1 |
    """)
    #expect(blocks == [
        .table(MarkdownTable(
            alignments: [.none],
            header: [[.text("A")]],
            rows: [[[.text("1")]]]
        ))
    ])
}

@Test func strikethrough() {
    let blocks = parseMarkdown("~~gone~~")
    #expect(blocks == [.paragraph([.strikethrough([.text("gone")])])])
}

@Test func inlineHTMLKeptAsLiteralText() {
    let blocks = parseMarkdown("a <b>bold</b> c")
    #expect(blocks == [.paragraph([.text("a <b>bold</b> c")])])
}

@Test func htmlBlockKeptAsLiteralParagraph() {
    let blocks = parseMarkdown("<div>\nhello\n</div>")
    #expect(blocks == [.paragraph([.text("<div>\nhello\n</div>")])])
}

@Test func imageAltAndSource() {
    let blocks = parseMarkdown("![alt text](/img.png)")
    #expect(blocks == [.paragraph([.image(alt: "alt text", source: "/img.png")])])
}

@Test func imageWithEmptySource() {
    let blocks = parseMarkdown("![x]()")
    #expect(blocks == [.paragraph([.image(alt: "x", source: "")])])
}

@Test func thematicBreak() {
    let blocks = parseMarkdown("above\n\n---\n\nbelow")
    #expect(blocks == [
        .paragraph([.text("above")]),
        .thematicBreak,
        .paragraph([.text("below")]),
    ])
}
