import HighlightKit
import SwiftUI
import Testing
@testable import MarkdownKit

@Suite struct MarkdownCodeHighlightTests {
    /// `ChatElements/Response.tsx:296-308`: no info string is "text", and
    /// Mermaid source is viewed as "text"; both stay plain.
    @Test(arguments: [("go", "go"), ("Python", "Python"), (nil, nil), ("mermaid", nil)] as [(String?, String?)])
    func fenceLanguageIsTheWebs(fence: String?, language: String?) {
        #expect(CodeHighlight.language(for: fence) == language)
    }

    @Test func tokensBecomeColoredRunsWithLineBreaks() async throws {
        let red = CodeColor(red: 0xFF, green: 0, blue: 0)
        let code = HighlightedCode(lines: [
            [.init(text: "let", color: red, fontStyle: .bold), .init(text: " a", color: nil)],
            [],
            [.init(text: "// c", color: red, fontStyle: [.italic, .underline, .strikethrough])],
        ])
        let highlighted = await CodeHighlight.attributed(code)
        let attributed = highlighted.whole
        #expect(String(attributed.characters) == "let a\n\n// c")
        #expect(highlighted.chunks.chunks == [attributed])
        let runs = attributed.runs.map { (String(attributed[$0.range].characters), $0.foregroundColor, $0.inlinePresentationIntent, $0.underlineStyle, $0.strikethroughStyle) }
        try #require(runs.count == 3)
        #expect(runs[0].0 == "let" && runs[0].1 == Color(red) && runs[0].2 == .stronglyEmphasized && runs[0].3 == nil)
        #expect(runs[1].0 == " a\n\n" && runs[1].1 == nil && runs[1].2 == nil)
        #expect(runs[2].0 == "// c" && runs[2].1 == Color(red) && runs[2].2 == .emphasized && runs[2].3 == .single && runs[2].4 == .single)
    }

    @Test func streamingTextExtendsOnlyTheSameLanguageAndTheme() {
        let earlier = CodeHighlight.Request(text: "func a", language: "go", theme: .dark)
        #expect(CodeHighlight.Request(text: "func a() {}", language: "go", theme: .dark).extends(earlier))
        #expect(earlier.extends(earlier))
        #expect(!CodeHighlight.Request(text: "func b", language: "go", theme: .dark).extends(earlier))
        #expect(!CodeHighlight.Request(text: "func a() {}", language: "rust", theme: .dark).extends(earlier))
        #expect(!CodeHighlight.Request(text: "func a() {}", language: "go", theme: .light).extends(earlier))
    }

    @Test func cacheEvictsTheLeastRecentlyUsed() {
        let cache = RecentCache<CodeHighlight.Request, AttributedString>(capacity: 2)
        let requests = ["a", "b", "c"].map { CodeHighlight.Request(text: $0, language: "go", theme: .dark) }
        cache[requests[0]] = AttributedString("a")
        cache[requests[1]] = AttributedString("b")
        #expect(cache[requests[0]] == AttributedString("a"))
        cache[requests[2]] = AttributedString("c")
        #expect(cache[requests[1]] == nil)
        #expect(cache[requests[0]] == AttributedString("a"))
        #expect(cache[requests[2]] == AttributedString("c"))
    }

    /// A new highlight of a grown block keeps the identity of each run it
    /// left unchanged, so only the changed runs draw again.
    @Test func unchangedRunsKeepTheirIdentity() async {
        let red = CodeColor(red: 0xFF, green: 0, blue: 0)
        func code(_ count: Int, lastColor: CodeColor?) -> HighlightedCode {
            HighlightedCode(lines: (1...count).map { [.init(text: "line \($0)", color: $0 == count ? lastColor : nil)] })
        }
        let run = CodeChunks.linesPerChunk
        let before = await CodeHighlight.attributed(code(2 * run + 1, lastColor: nil)).chunks
        let after = await CodeHighlight.attributed(code(2 * run + 3, lastColor: red), reusing: before).chunks
        #expect(after.lineCounts == [run, run, 3])
        #expect(after.identities[0] === before.identities[0])
        #expect(after.identities[1] === before.identities[1])
        #expect(after.identities[2] !== before.identities[2])
        let recolored = await CodeHighlight.attributed(code(2 * run + 1, lastColor: red), reusing: before).chunks
        #expect(recolored.identities[0] === before.identities[0])
        #expect(recolored.identities[2] !== before.identities[2])
    }

    @Test func aGrowingBlockKeepsOneEntry() {
        let cache = CodeHighlightCache.Entries(capacity: 2)
        let finished = CodeHighlight.Request(text: "done", language: "go", theme: .dark)
        CodeHighlightCache.store(CodeText(plain: "done"), for: finished, replacing: nil, in: cache)
        var shown: CodeHighlight.Request?
        for length in 1...10 {
            let request = CodeHighlight.Request(text: String(repeating: "x", count: length), language: "go", theme: .dark)
            CodeHighlightCache.store(CodeText(plain: request.text), for: request, replacing: shown, in: cache)
            shown = request
        }
        #expect(cache[finished]?.whole == AttributedString("done"))
        #expect(cache[CodeHighlight.Request(text: "xxxxxxxxxx", language: "go", theme: .dark)] != nil)
        #expect(cache[CodeHighlight.Request(text: "xxxxxxxxx", language: "go", theme: .dark)] == nil)
        // Another theme's colors are another entry.
        let light = CodeHighlight.Request(text: "xxxxxxxxxxx", language: "go", theme: .light)
        CodeHighlightCache.store(CodeText(plain: "light"), for: light, replacing: shown, in: cache)
        #expect(cache[CodeHighlight.Request(text: "xxxxxxxxxx", language: "go", theme: .dark)] != nil)
    }
}
