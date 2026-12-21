import Testing
@testable import MarkdownKit

@Suite struct ThinkingTitleTests {
    @Test("returns the default title for empty text")
    func defaultTitleForEmptyText() {
        let result = thinkingDisclosureDisplay("  ", isStreaming: false)
        #expect(result == ThinkingDisclosureDisplay(title: "Thinking", body: "  "))
    }

    @Test("truncates long text without a heading into the title")
    func truncatesLongTextWithoutHeading() {
        let text = String(repeating: "a", count: 120) + " more"
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == String(repeating: "a", count: 100) + "…")
        #expect(result.body == text)
    }

    @Test("counts the title length in graphemes", arguments: ["\u{1F600}", "e\u{301}"])
    func countsTitleLengthInGraphemes(grapheme: String) {
        let text = String(repeating: grapheme, count: 101)
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == String(repeating: grapheme, count: 100) + "…")
        #expect(result.body == text)
    }

    @Test("ends the title with an ellipsis when the bounded source is cut")
    func ellipsisWhenBoundedSourceIsCut() {
        let text = "[docs](https://example.com/\(String(repeating: "x", count: 365))) then \u{1F600} more"
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "docs then…")
        #expect(result.body == text)
    }

    @Test("keeps single tildes and drops double-tilde delimiters", arguments: [
        ("### Estimating ~5 min, ~~not~~ 10~15 min\nbody", "Thinking about estimating ~5 min, not 10~15 min"),
        ("About é🙂 ~5 min, so 10~15 min total", "About é🙂 ~5 min, so 10~15 min total"),
    ])
    func keepsSingleTildes(text: String, title: String) {
        #expect(thinkingDisclosureDisplay(text, isStreaming: false).title == title)
        #expect(thinkingDisclosureDisplay(text, isStreaming: true).title == title)
    }

    @Test("strips inline Markdown from the preview title")
    func stripsInlineMarkdownFromPreviewTitle() {
        let text = "Check **the** `config` in [docs](https://example.com)\nnow."
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Check the config in docs now.")
        #expect(result.body == text)
    }

    @Test("previews the text the body renders", arguments: [
        ("This is **strong and *emphasized* text** now", "This is strong and emphasized text now"),
        ("This is __strong and _emphasized_ text__ now", "This is strong and emphasized text now"),
        ("See [docs](https://example.com/a_(b)) next", "See docs next"),
        ("See ![docs](https://example.com/a_(b).png) next", "See docs next"),
        ("Use [state](draft value) before updating", "Use [state](draft value) before updating"),
        (
            "Check `Promise<User>`, `*args*`, 0 < n and n > 0 in user_id_field and APP__DB__URL",
            "Check Promise<User>, *args*, 0 < n and n > 0 in user_id_field and APP__DB__URL"
        ),
        (
            "Render <ComponentName prop={value} /> and keep \\*literal\\* stars",
            "Render <ComponentName prop={value} /> and keep *literal* stars"
        ),
        ("Use ``foo`bar``, x`` `y` ``z and ```a` as typed", "Use foo`bar, x`y`z and ```a` as typed"),
        ("Compute 2 * n * m, then compare 2 ** 10 and 3 ** 5", "Compute 2 * n * m, then compare 2 ** 10 and 3 ** 5"),
    ])
    func previewsTextTheBodyRenders(text: String, title: String) {
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == title)
        #expect(result.body == text)
    }

    @Test("uses the text as the title when there is no heading")
    func usesTextAsTitleWithoutHeading() {
        let result = thinkingDisclosureDisplay("Let me think this through.", isStreaming: false)
        #expect(result.title == "Let me think this through.")
        #expect(result.body == "Let me think this through.")
    }

    @Test("keeps the default title while a heading streams in", arguments: [
        "**Checking the co", "__Checking the co", "  \n###",
    ])
    func keepsDefaultTitleWhileHeadingStreamsIn(text: String) {
        let result = thinkingDisclosureDisplay(text, isStreaming: true)
        #expect(result.title == "Thinking")
        #expect(result.body == text)
    }

    @Test("previews unclosed emphasis once streaming ends")
    func previewsUnclosedEmphasisOnceStreamingEnds() {
        let result = thinkingDisclosureDisplay("**Checking the co", isStreaming: false)
        #expect(result.title == "**Checking the co")
        #expect(result.body == "**Checking the co")
    }

    @Test("hides unclosed inline markup in the preview while streaming")
    func hidesUnclosedInlineMarkupWhileStreaming() {
        let result = thinkingDisclosureDisplay("I should **inspect", isStreaming: true)
        #expect(result.title == "I should inspect")
        #expect(result.body == "I should **inspect")
    }

    @Test("previews closed emphasis while streaming")
    func previewsClosedEmphasisWhileStreaming() {
        let result = thinkingDisclosureDisplay("**Checking** the co", isStreaming: true)
        #expect(result.title == "Checking the co")
        #expect(result.body == "**Checking** the co")
    }

    @Test("uses the first ATX heading and removes it from the body")
    func usesFirstATXHeading() {
        let text = [
            "I need to inspect the configuration.",
            "",
            "### Configuring model settings",
            "The model has several options.",
        ].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about configuring model settings")
        #expect(result.body == [
            "I need to inspect the configuration.",
            "",
            "The model has several options.",
        ].joined(separator: "\n"))
    }

    @Test("preserves existing body content before the first heading")
    func preservesBodyContentBeforeFirstHeading() {
        let text = [
            "  I need to inspect the configuration.",
            "",
            "### Configuring model settings",
            "The model has several options.",
        ].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about configuring model settings")
        #expect(result.body == [
            "  I need to inspect the configuration.",
            "",
            "The model has several options.",
        ].joined(separator: "\n"))
    }

    @Test("uses a leading header-like paragraph and removes it from the body")
    func usesLeadingHeaderLikeParagraph() {
        let text = [
            "**Configuring model settings**",
            "",
            "I need to inspect the model configuration.",
        ].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about configuring model settings")
        #expect(result.body == "I need to inspect the model configuration.")
    }

    @Test("uses a body-only emphasized heading")
    func usesBodyOnlyEmphasizedHeading() {
        let result = thinkingDisclosureDisplay("**Checking tool execution**", isStreaming: false)
        #expect(result.title == "Thinking about checking tool execution")
        #expect(result.body == "")
    }

    @Test("keeps ordinary opening sentences in the body")
    func keepsOrdinaryOpeningSentences() {
        let text = [
            "I need to inspect the model configuration",
            "",
            "The model has several options.",
        ].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "I need to inspect the model configuration The model has several options.")
        #expect(result.body == text)
    }

    @Test("uses setext headings and removes them from the body")
    func usesSetextHeadings() {
        let text = [
            "Configuring model settings",
            "---",
            "The model has several options.",
        ].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about configuring model settings")
        #expect(result.body == "The model has several options.")
    }

    @Test("uses a setext heading with an underline too long to parse")
    func usesSetextHeadingWithTooLongUnderline() {
        let text = "Title\n\(String(repeating: "-", count: 399))\n\n## Next"
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about title")
        #expect(result.body == "## Next")
    }

    @Test("does not treat list items as headings", arguments: [
        ("- Leap years are divisible by 4\n-", "- Leap years are divisible by 4 -"),
        ("1. First step\n\n2. Second step", "1. First step 2. Second step"),
    ])
    func doesNotTreatListItemsAsHeadings(text: String, title: String) {
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == title)
        #expect(result.body == text)
    }

    @Test("keeps task states and footnote references", arguments: [
        ("- [ ] Verify migration\n- [x] Run tests", "- [ ] Verify migration - [x] Run tests"),
        ("Compare A[^1]B first.\n\n[^1]: note", "Compare A[^1]B first. note"),
    ])
    func keepsTaskStatesAndFootnoteReferences(text: String, title: String) {
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == title)
        #expect(result.body == text)
    }

    @Test("previews a first heading too long to parse", arguments: [
        "# Plan \(String(repeating: "step ", count: 100))\n\n## Next",
        "Plan \(String(repeating: "step ", count: 100))\n---\n\n## Next",
    ])
    func previewsFirstHeadingTooLongToParse(text: String) {
        let title = "Plan \(String(repeating: "step ", count: 19).trimmingCharacters(in: .whitespaces))…"
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == title)
        #expect(result.body == text)
    }

    @Test("scans past a long line that is not a heading", arguments: ["- ", "> "])
    func scansPastLongLineThatIsNotAHeading(marker: String) {
        let body = "\(marker)\(String(repeating: "step ", count: 100))\n---\n\n"
        let result = thinkingDisclosureDisplay("\(body)## Next", isStreaming: false)
        #expect(result.title == "Thinking about next")
        #expect(result.body == body)
    }

    @Test("ignores headings inside fenced code blocks")
    func ignoresHeadingsInsideFencedCodeBlocks() {
        let text = ["```md", "# Not the title", "```", "## Reviewing logs", "Done"].joined(separator: "\n")
        let result = thinkingDisclosureDisplay(text, isStreaming: false)
        #expect(result.title == "Thinking about reviewing logs")
        #expect(result.body == ["```md", "# Not the title", "```", "Done"].joined(separator: "\n"))
    }

    @Test("cleans common inline markdown from headings")
    func cleansCommonInlineMarkdownFromHeadings() {
        let result = thinkingDisclosureDisplay(
            "### **Configuring** `model` settings [docs](https://example.com) ###",
            isStreaming: false
        )
        #expect(result.title == "Thinking about configuring model settings docs")
        #expect(result.body == "")
    }

    @Test("preserves acronym and mixed-case heading starts")
    func preservesAcronymAndMixedCaseHeadingStarts() {
        #expect(
            thinkingDisclosureDisplay("### API configuration", isStreaming: false).title
                == "Thinking about API configuration"
        )
        #expect(
            thinkingDisclosureDisplay("### GitHub Actions", isStreaming: false).title
                == "Thinking about GitHub Actions"
        )
    }

    @Test("a header-like paragraph after blank lines is the heading, after text it is not")
    func headerLikeParagraphNeedsOnlyBlankLinesBefore() {
        let leading = thinkingDisclosureDisplay("\n   \n\t\nPlan the fix\n\nRead the queue first.", isStreaming: false)
        #expect(leading.title == "Thinking about plan the fix")
        #expect(leading.body == "Read the queue first.")
        let later = thinkingDisclosureDisplay("Read the queue first.\n\nPlan the fix\n\nThen the lock.", isStreaming: false)
        #expect(later.title == "Read the queue first. Plan the fix Then the lock.")
    }

    @Test("a finished block's display is kept per text and default title")
    func finishedDisplaysAreKeptPerTitle() {
        let text = "Check the claim loop before the lock."
        let first = thinkingDisclosureDisplay(text, isStreaming: false, defaultTitle: "Thinking")
        #expect(thinkingDisclosureDisplay(text, isStreaming: false, defaultTitle: "Thinking") == first)
        #expect(thinkingDisclosureDisplay("**Check", isStreaming: true, defaultTitle: "Denken").title == "Denken")
        #expect(thinkingDisclosureDisplay("", isStreaming: false, defaultTitle: "Denken").title == "Denken")
        #expect(thinkingDisclosureDisplay("", isStreaming: false, defaultTitle: "Thinking").title == "Thinking")
    }
}