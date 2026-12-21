import CoderModels
import Testing
@testable import ConversationFeature

/// The trigger reader before D101, which copied the text into an array of
/// characters on every keystroke. The current one must agree with it.
private func legacySlashTrigger(in text: String, caret: Int) -> SlashTrigger? {
    let characters = Array(text)
    guard caret >= 0, caret <= characters.count else { return nil }
    let beforeCaret = characters[..<caret]
    let lineStart = (beforeCaret.lastIndex(of: "\n") ?? -1) + 1
    guard let match = parseSkillTrigger(String(characters[lineStart..<caret])) else { return nil }
    return SlashTrigger(slashOffset: lineStart + match.slashOffset, query: match.query, caretOffset: caret, text: text)
}

@MainActor
@Suite("Slash trigger equivalence")
struct SlashTriggerEquivalenceTests {
    private let pieces = [
        "/", "/", " ", "\n", "\r\n", "\t", "\u{00A0}", "\u{3000}", "a", "Z", "-", "_", ":", "é", "e\u{0301}",
        "ß", "日本", "👩‍💻", "👍🏽", "🇺🇸", "🇫🇷", "\u{200B}", "\u{2060}", "\u{202E}", "\u{E0041}", "\u{FE0F}", "skill",
    ]

    private let corpus = [
        "", "/", "/deploy", "run /deploy", "a/b", "/a/b", "line one\n/review", "line one\r\n/review",
        "/café", "/cafe\u{0301} now", "émoji 👩‍💻/x", "/👩‍💻", "🇺🇸/flag", "/\u{200B}hidden", "\u{200B}/zw",
        "/a\u{2060}b", "\u{202E}/rtl", "tab\t/t", "nbsp\u{00A0}/n", "wide\u{3000}/w", "//", "/ /", "\n\n/", "x\n",
        "日本語/スキル", "/日本語", "a /b\nc /d\re /f",
    ]

    private func check(_ text: String) {
        for caret in -1...(text.count + 1) {
            #expect(
                ComposerModel.slashTrigger(in: text, caret: caret) == legacySlashTrigger(in: text, caret: caret),
                "\(text.unicodeScalars.map { String($0.value, radix: 16) }) caret \(caret)"
            )
        }
    }

    @Test("Every caret position of the fixed corpus reads the same trigger as before")
    func fixedCorpus() {
        for text in corpus { check(text) }
    }

    @Test("Every caret position of generated text reads the same trigger as before")
    func generatedCorpus() {
        var seed: UInt64 = 0x5EED
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0..<600 {
            check((0..<next(14)).map { _ in pieces[next(pieces.count)] }.joined())
        }
    }

    @Test("A long draft reads the trigger at its end")
    func longDraft() {
        let text = String(repeating: "word é ", count: 3000) + "/rev"
        let trigger = ComposerModel.slashTrigger(in: text, caret: text.count)
        #expect(trigger == legacySlashTrigger(in: text, caret: text.count))
        #expect(trigger?.query == "rev")
    }
}
