import Foundation
import Testing
@testable import MarkdownKit

private func link(_ destination: String, _ text: String) -> MarkdownInline {
    .link(destination: destination, children: [.text(text)])
}

private func paragraph(_ source: String, options: MarkdownParseOptions = MarkdownParseOptions()) -> [MarkdownInline] {
    guard case .paragraph(let inlines)? = parseMarkdown(source, options: options).first else { return [] }
    return inlines
}

@Suite("GFM autolink literals (remark-gfm 4.0.1)")
struct MarkdownAutolinkTests {
    // Expected values are what micromark-extension-gfm-autolink-literal 2.1.0
    // with mdast-util-gfm-autolink-literal 2.0.1 produce for the same input.
    @Test("Bare URLs, www hosts and emails link; trailing punctuation stays text", arguments: [
        ("See https://github.com/coder/coder.", [.text("See "), link("https://github.com/coder/coder", "https://github.com/coder/coder"), .text(".")]),
        ("Docs at www.example.com/docs, today", [.text("Docs at "), link("http://www.example.com/docs", "www.example.com/docs"), .text(", today")]),
        ("Mail jordan@example.com!", [.text("Mail "), link("mailto:jordan@example.com", "jordan@example.com"), .text("!")]),
        ("Open http://localhost:3000/agents now", [.text("Open "), link("http://localhost:3000/agents", "http://localhost:3000/agents"), .text(" now")]),
        ("Read (https://en.wikipedia.org/wiki/Foo_(bar)) first", [.text("Read ("), link("https://en.wikipedia.org/wiki/Foo_(bar)", "https://en.wikipedia.org/wiki/Foo_(bar)"), .text(") first")]),
        ("Say \"www.example.com\" aloud", [.text("Say \""), link("http://www.example.com", "www.example.com"), .text("\" aloud")]),
        ("Wait https://x.com/a... ok", [.text("Wait "), link("https://x.com/a", "https://x.com/a"), .text("... ok")]),
        ("www.example.com/search?q=a&hl=en;", [link("http://www.example.com/search?q=a&hl=en", "www.example.com/search?q=a&hl=en"), .text(";")]),
        ("HTTPS://X.COM/Y", [link("HTTPS://X.COM/Y", "HTTPS://X.COM/Y")]),
    ] as [(String, [MarkdownInline])])
    func links(source: String, expected: [MarkdownInline]) {
        #expect(paragraph(source) == expected)
    }

    @Test("Near misses stay text", arguments: [
        "Path a/b@c.com stays",
        "Not http://www.a_b.com here",
        "ahttp://x.com",
        "user@example.co1",
        "https:// alone",
    ])
    func nearMisses(source: String) {
        #expect(paragraph(source) == [.text(source)])
    }

    @Test("Written links and code keep their own text; headings, emphasis and cells get links")
    func scope() {
        #expect(paragraph("[see https://a.com](https://b.com) and `https://c.com`") == [
            .link(destination: "https://b.com", children: [.text("see https://a.com")]),
            .text(" and "),
            .code("https://c.com"),
        ])
        #expect(paragraph("**see https://a.com**") == [.strong([.text("see "), link("https://a.com", "https://a.com")])])
        #expect(parseMarkdown("# www.coder.com") == [.heading(level: 1, [link("http://www.coder.com", "www.coder.com")])])
        guard case .table(let table)? = parseMarkdown("| a |\n| - |\n| x@y.io |").first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.rows == [[[link("mailto:x@y.io", "x@y.io")]]])
    }

    @Test("A user message keeps its line breaks around a link")
    func userLineBreaks() {
        let options = MarkdownParseOptions(preservesSoftBreaks: true)
        #expect(paragraph("look\nhttps://a.com\nthanks", options: options) == [
            .text("look"), .lineBreak, link("https://a.com", "https://a.com"), .lineBreak, .text("thanks"),
        ])
    }

    @Test("Text that cmark splits at an unmatched delimiter links as one URL")
    func splitText() {
        #expect(paragraph("see https://x.com/a_b*c here") == [
            .text("see "), link("https://x.com/a_b*c", "https://x.com/a_b*c"), .text(" here"),
        ])
    }

    @Test("Quotes, dots and dashes stay as typed, as on the web (no smart punctuation)")
    func noSmartPunctuation() {
        #expect(paragraph("It's \"quoted\"... use --force or ---") == [.text("It's \"quoted\"... use --force or ---")])
        #expect(paragraph("see https://x.com/it's...") == [.text("see "), link("https://x.com/it's", "https://x.com/it's"), .text("...")])
    }

    @Test("While a message streams, a link only grows from where it starts")
    func streamingPrefixes() {
        let source = "Opened https://github.com/coder/coder/pull/123 (see www.example.com/docs.) and mailed jordan@example.com, then http://localhost:3000/agents?x=1."
        let final = linkSpans(paragraph(source))
        #expect(final.map(\.text) == [
            "https://github.com/coder/coder/pull/123", "www.example.com/docs", "jordan@example.com", "http://localhost:3000/agents?x=1",
        ])
        for length in 1...source.count {
            let spans = linkSpans(paragraph(String(source.prefix(length))))
            for span in spans {
                let target = final.first { $0.start == span.start }
                #expect(target != nil && target!.text.hasPrefix(span.text), "prefix \(length): \(span.text) at \(span.start)")
            }
            #expect(Set(spans.map(\.start)).count == spans.count)
        }
    }

    /// A ratio and not a time limit, so a loaded host cannot fail it: 8
    /// times the text takes 8 to 13 times as long here and 64 times in a
    /// quadratic scan. Each size keeps its fastest of 5 runs.
    @Test("Near-miss text stays linear: 8 times the text takes well under 64 times as long", arguments: NearMiss.allCases)
    func linearTime(nearMiss: NearMiss) {
        let large = nearMiss.text(50_000)
        let small = nearMiss.text(50_000 / 8)
        #expect(large.utf16.count >= 50_000)
        let ratio = Self.fastest(large) / Self.fastest(small)
        #expect(ratio < 32, "\(ratio)")
    }

    @Test("Rejected domain caching preserves existing links", arguments: [
        ("www._www.a_b.c", [.text("www._www.a_b.c")]),
        ("www.a_b.www/c.d", [.text("www.a_b.www/c.d")]),
        ("www.a_b.www.c.d", [link("http://www.a_b.www.c.d", "www.a_b.www.c.d")]),
        ("www._a.b.c www._x", [link("http://www._a.b.c", "www._a.b.c"), .text(" www._x")]),
        ("www.a.b_c www.a.b", [.text("www.a.b_c "), link("http://www.a.b", "www.a.b")]),
        ("_www.a_b_www.c.d", [.text("_"), link("http://www.a_b_www.c.d", "www.a_b_www.c.d")]),
    ] as [(String, [MarkdownInline])])
    func rejectedDomainCaching(source: String, expected: [MarkdownInline]) {
        #expect(paragraph(source) == expected)
    }

    @Test("Repeated rejected www runs stay under two seconds")
    func repeatedRejectedWwwRun() {
        let source = String(repeating: "www._", count: 50_000) + "www._x"
        let clock = ContinuousClock()
        var blocks: [MarkdownBlock] = []
        let duration = clock.measure {
            blocks = parseMarkdown(source)
        }
        #expect(duration < .seconds(2))
        #expect(blocks == [.paragraph([.text(source)])])
    }

    private static func fastest(_ text: String) -> Duration {
        let clock = ContinuousClock()
        return (0..<5).map { _ in clock.measure { _ = autolinkLiterals(text) } }.min() ?? .zero
    }

    enum NearMiss: CaseIterable, Sendable {
        case mixed, trailingPunctuation, wwwRun, emailRun

        /// About `count` characters that almost form links.
        func text(_ count: Int) -> String {
            switch self {
            case .mixed:
                let unit = "a.b@c (d) e.f_g www_x.y_ h@i. http:/j k.(l)m. "
                return String(repeating: unit, count: count / unit.count + 1)
            case .trailingPunctuation:
                return "http://x.com/" + String(repeating: "!", count: count) + "a"
            case .wwwRun:
                return String(repeating: "www.", count: count / 5) + String(repeating: "a", count: count / 5) + "_.com"
            case .emailRun:
                return String(repeating: "a", count: count) + "@"
            }
        }
    }
}

private struct LinkSpan {
    var start: Int
    var text: String
}

/// Links with their offset in the paragraph's plain text.
private func linkSpans(_ inlines: [MarkdownInline]) -> [LinkSpan] {
    var offset = 0
    var spans: [LinkSpan] = []
    for inline in inlines {
        switch inline {
        case .text(let text):
            offset += text.utf16.count
        case .link(_, let children):
            let text = children.map { if case .text(let text) = $0 { text } else { "" } }.joined()
            spans.append(LinkSpan(start: offset, text: text))
            offset += text.utf16.count
        default:
            break
        }
    }
    return spans
}
