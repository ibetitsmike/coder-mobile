import HighlightKit
import SwiftUI

/// A code block's highlighted text, built off the main actor and kept so a
/// recreated cell shows its colors at once.
struct CodeHighlight: Sendable {
    struct Request: Hashable, Sendable {
        var text: String
        /// nil when the block stays plain.
        var language: String?
        var theme: CodeTheme

        /// Whether `self` is `earlier` grown by streaming: the same block with
        /// text appended.
        func extends(_ earlier: Request) -> Bool {
            language == earlier.language && theme == earlier.theme && text.hasPrefix(earlier.text)
        }
    }

    var request: Request
    var text: CodeText

    /// The web's language for a fence (`ChatElements/Response.tsx:293-308`):
    /// the `language-*` class, else "text", and Mermaid source as "text".
    static func language(for fence: String?) -> String? {
        guard let fence, fence != "mermaid" else { return nil }
        return fence
    }

    /// Colors without a font, so Dynamic Type changes keep the cached result.
    /// Runs equal to one in `previous` keep its identity, so they do not
    /// draw again.
    @concurrent static func attributed(_ code: HighlightedCode, reusing previous: CodeChunks? = nil) async -> CodeText {
        var whole = AttributedString()
        var chunks = CodeChunks()
        var colors: [CodeColor: Color] = [:]
        for (index, line) in code.lines.enumerated() {
            var out = AttributedString()
            for token in line {
                var run = AttributedString(token.text)
                if let color = token.color {
                    let swiftUIColor = colors[color] ?? Color(color)
                    colors[color] = swiftUIColor
                    run.foregroundColor = swiftUIColor
                }
                var intent: InlinePresentationIntent = []
                if token.fontStyle.contains(.italic) { intent.insert(.emphasized) }
                if token.fontStyle.contains(.bold) { intent.insert(.stronglyEmphasized) }
                if !intent.isEmpty { run.inlinePresentationIntent = intent }
                if token.fontStyle.contains(.underline) { run.underlineStyle = .single }
                if token.fontStyle.contains(.strikethrough) { run.strikethroughStyle = .single }
                out += run
            }
            if index > 0 { whole += AttributedString("\n") }
            whole += out
            chunks.appendLine(out)
        }
        if let previous { chunks.reuseIdentities(of: previous) }
        return CodeText(whole: whole, chunks: chunks)
    }
}

public func highlightedCode(
    _ text: String,
    fileName: String,
    colorScheme: ColorScheme
) async -> AttributedString? {
    guard let code = await CodeHighlighter.shared.highlight(text, fileName: fileName, theme: CodeTheme(colorScheme)) else {
        return nil
    }
    return await CodeHighlight.attributed(code).whole
}

/// A code block's text: whole for a finished block, and in runs of lines
/// for one still growing.
struct CodeText: Sendable {
    var whole: AttributedString
    var chunks: CodeChunks

    init(whole: AttributedString, chunks: CodeChunks) {
        self.whole = whole
        self.chunks = chunks
    }

    init(plain text: String) {
        whole = AttributedString(text)
        chunks = CodeChunks().appending(plain: Substring(text))
    }
}

/// A growing code block as one `Text` per run of lines, so each revealed
/// token lays out and draws only the last run, not the whole block. The
/// line feed between two runs is left out; `CodeChunkLayout` puts each run
/// on the line grid of the whole text.
struct CodeChunks: Sendable, Equatable {
    static let linesPerChunk = 8

    private(set) var chunks: [AttributedString] = []
    /// Renewed on each change of its chunk, so views compare a chunk in one
    /// step: comparing attributed strings walks their characters.
    private(set) var identities: [Identity] = []
    /// The lines each chunk draws: one more than its line breaks, CRLF
    /// counting once.
    private(set) var lineCounts: [Int] = []
    private var lastChunkLineFeeds = 0
    /// A carriage return ended the text so far; a line feed may follow it.
    private var pendingCarriageReturn = false
    /// A run ends only after a line with text: a break at its end would
    /// draw an empty line, or not, where the whole text draws one.
    private var lastLineIsEmpty = true

    /// Appends `line` as the next line. It holds no line feed.
    mutating func appendLine(_ line: AttributedString) {
        if chunks.isEmpty { startChunk() } else { lineFeed() }
        changeLast { $0 += line }
        scan(line.unicodeScalars)
    }

    /// The chunks with `plain` text added after the last line.
    func appending(plain: Substring) -> CodeChunks {
        var result = self
        if result.chunks.isEmpty { result.startChunk() }
        let scalars = plain.unicodeScalars
        var start = scalars.startIndex
        var index = start
        while index < scalars.endIndex {
            if scalars[index] == "\n" {
                result.appendContent(plain.unicodeScalars[start..<index])
                result.lineFeed()
                start = scalars.index(after: index)
            }
            index = scalars.index(after: index)
        }
        result.appendContent(plain.unicodeScalars[start...])
        return result
    }

    private mutating func appendContent(_ scalars: Substring.UnicodeScalarView) {
        guard !scalars.isEmpty else { return }
        changeLast { $0 += AttributedString(String(String.UnicodeScalarView(scalars))) }
        scan(scalars)
    }

    final class Identity: Sendable {}

    mutating func reuseIdentities(of other: CodeChunks) {
        for index in 0..<min(chunks.count, other.chunks.count)
        where lineCounts[index] == other.lineCounts[index] && chunks[index] == other.chunks[index] {
            identities[index] = other.identities[index]
        }
    }

    static func == (lhs: CodeChunks, rhs: CodeChunks) -> Bool {
        lhs.lineCounts == rhs.lineCounts && lhs.identities.elementsEqual(rhs.identities, by: ===)
    }

    private mutating func changeLast(_ change: (inout AttributedString) -> Void) {
        change(&chunks[chunks.count - 1])
        identities[identities.count - 1] = Identity()
    }

    private mutating func startChunk() {
        chunks.append(AttributedString())
        identities.append(Identity())
        lineCounts.append(1)
        lastChunkLineFeeds = 0
        lastLineIsEmpty = true
    }

    private mutating func lineFeed() {
        let last = chunks.count - 1
        if lastChunkLineFeeds + 1 >= Self.linesPerChunk, !lastLineIsEmpty {
            if pendingCarriageReturn {
                changeLast { _ = $0.unicodeScalars.removeLast() }
                lineCounts[last] -= 1
            }
            pendingCarriageReturn = false
            startChunk()
            return
        }
        changeLast { $0 += AttributedString("\n") }
        if !pendingCarriageReturn { lineCounts[last] += 1 }
        lastChunkLineFeeds += 1
        pendingCarriageReturn = false
        lastLineIsEmpty = true
    }

    /// Text without line feeds.
    private mutating func scan<Scalars: Sequence<Unicode.Scalar>>(_ scalars: Scalars) {
        let last = chunks.count - 1
        for scalar in scalars {
            if pendingCarriageReturn {
                pendingCarriageReturn = false
                lastLineIsEmpty = true
            }
            switch scalar {
            case "\r":
                lineCounts[last] += 1
                pendingCarriageReturn = true
            case "\u{2028}", "\u{2029}", "\u{85}":
                lineCounts[last] += 1
                lastLineIsEmpty = true
            default:
                lastLineIsEmpty = false
            }
        }
    }
}

extension CodeTheme {
    init(_ scheme: ColorScheme) {
        self = scheme == .light ? .light : .dark
    }
}

extension Color {
    init(_ color: CodeColor) {
        self.init(
            .sRGB,
            red: Double(color.red) / 255,
            green: Double(color.green) / 255,
            blue: Double(color.blue) / 255,
            opacity: Double(color.alpha) / 255
        )
    }
}

/// The most recently highlighted blocks, readable from `body`.
enum CodeHighlightCache {
    typealias Entries = RecentCache<CodeHighlight.Request, CodeText>
    static let shared = Entries(capacity: 64)

    /// Keeps a block's colors. A block that grew drops the entry for its
    /// shorter text, so a streaming block holds one entry, its newest, and
    /// does not push finished blocks out.
    static func store(
        _ text: CodeText, for request: CodeHighlight.Request,
        replacing shown: CodeHighlight.Request?, in cache: Entries = shared
    ) {
        if let shown, shown != request, request.extends(shown) { cache[shown] = nil }
        cache[request] = text
    }
}
