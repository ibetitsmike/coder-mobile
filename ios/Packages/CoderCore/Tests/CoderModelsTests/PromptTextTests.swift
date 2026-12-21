import Testing
@testable import CoderModels

@Suite("Prompt text")
struct PromptTextTests {
    @Test("CRLF and lone CR become LF")
    func lineEndings() {
        #expect(PromptText.sanitize("a\r\nb") == "a\nb")
        #expect(PromptText.sanitize("a\rb") == "a\nb")
        #expect(PromptText.sanitize("a\r\n\nb") == "a\n\nb")
    }

    @Test("Invisible code points are stripped and counted")
    func invisible() {
        let text = "a\u{200B}b\u{00AD}c\u{FEFF}d\u{202E}e"
        #expect(PromptText.sanitize(text) == "abcde")
        #expect(PromptText.countInvisibleCharacters(text) == 4)
    }

    @Test("ZWNJ is kept and not counted")
    func zwnj() {
        #expect(PromptText.sanitize("a\u{200C}b") == "a\u{200C}b")
        #expect(PromptText.countInvisibleCharacters("a\u{200C}b") == 0)
    }

    @Test("An emoji is kept and not counted")
    func emoji() {
        #expect(PromptText.sanitize("\u{1F44D} ship it") == "\u{1F44D} ship it")
        #expect(PromptText.countInvisibleCharacters("\u{1F44D} ship it") == 0)
    }

    @Test("Trailing spaces and tabs are trimmed on each line")
    func trailingPerLine() {
        #expect(PromptText.sanitize("ab \t\ncd\t  \n") == "ab\ncd")
        #expect(PromptText.sanitize("ab\r\ncd\t\r\n") == "ab\ncd")
    }

    @Test("Four newlines collapse to two")
    func collapse() {
        #expect(PromptText.sanitize("a\n\n\n\nb") == "a\n\nb")
        #expect(PromptText.sanitize("a\n\n\n\n\n\nb") == "a\n\nb")
    }

    @Test("Leading and trailing whitespace of the whole text is trimmed")
    func outerTrim() {
        #expect(PromptText.sanitize("  a\nb  ") == "a\nb")
        #expect(PromptText.sanitize("\n\na\n\n") == "a")
    }

    @Test("U+0085 counts as whitespace and is trimmed at the end")
    func nel() {
        #expect(PromptText.sanitize("a\u{85}") == "a")
        #expect(PromptText.sanitize("\u{85}a") == "a")
    }

    @Test("Whitespace-only text sanitizes to empty")
    func empty() {
        #expect(PromptText.sanitize("  \n\n") == "")
        #expect(PromptText.sanitize("") == "")
    }

    @Test("The counter sees what sanitize strips")
    func counterMatchesSanitize() {
        let text = "\u{FEFF}x \u{200B}\u{200C}y\u{202E}\n"
        #expect(PromptText.countInvisibleCharacters(text) == 3)
        #expect(PromptText.sanitize(text) == "x \u{200C}y")
    }
}