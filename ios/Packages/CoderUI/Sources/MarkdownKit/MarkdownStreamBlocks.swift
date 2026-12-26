import Foundation
import Markdown

/// The blocks of a message that is still arriving, parsed so that a finished
/// block is parsed once: streamdown's `parseMarkdownIntoBlocks` and memoized
/// blocks, which render again only the block that is still growing. A block
/// is a top-level child of the cmark document, so the result is always the
/// full parse of the text after `repair`.
@MainActor
final class MarkdownStreamParser {
    typealias Repair = @MainActor (_ text: String, _ finished: Bool) -> String

    private let repair: Repair
    private var options: MarkdownParseOptions?
    /// The text of the last call, to tell an extension from a new text.
    private var previous = ""
    /// The UTF-8 length of the source of `finished`, a prefix of `previous`
    /// that ends at a line start.
    private(set) var finishedLength = 0
    private var finished: [MarkdownBlock] = []
    /// The first `finishedLength` bytes of `previous`, repaired.
    private var finishedSource = ""
    /// How much of `previous` was scanned for `]:`.
    private var scannedLength = 0
    /// A link reference definition changes earlier blocks (swift-markdown
    /// also reads a footnote definition as one), and every definition holds
    /// `]:`. From the first `]:`, even one inside code, the whole text is
    /// parsed each time, as for a text that is not streaming.
    private(set) var parsesWholeText = false

    init(repair: @escaping Repair = { MarkdownRepair.shared($0, finished: $1) }) {
        self.repair = repair
    }

    func parse(_ source: String, options: MarkdownParseOptions) -> (blocks: [MarkdownBlock], endsInOpenFence: Bool) {
        var source = source
        if options != self.options || !hasUTF8Prefix(&source, previous) {
            self.options = options
            finishedLength = 0
            finished = []
            finishedSource = ""
            scannedLength = 0
            parsesWholeText = false
        }
        previous = source
        scanForWholeTextMarkers(&source)

        let tail = text(source, from: finishedLength)
        let document = Document(parsing: tail, options: .disableSmartOpts)
        let children = Array(document.children)
        let cut = finishedChildren(children, in: tail)
        // Source positions are relative to the tail, the text cmark parsed.
        let converter = MarkdownConverter(source: tail, options: options)
        if cut.count > 0 {
            let source = text(tail, to: cut.length)
            let repaired = repair(source, true)
            finishedSource += repaired
            finishedLength += cut.length
            if !parsesWholeText {
                finished += repaired == source
                    ? children[..<cut.count].compactMap { converter.block($0) }
                    : parseMarkdown(repaired, options: options)
            }
        }
        let growing = text(tail, from: cut.length)
        let repaired = repair(growing, false)
        let blocks = if parsesWholeText {
            parseMarkdown(finishedSource + repaired, options: options)
        } else if repaired == growing {
            finished + children[cut.count...].compactMap { converter.block($0) }
        } else {
            finished + parseMarkdown(repaired, options: options)
        }
        return (blocks, endsInOpenFence(document, source: tail))
    }

    /// How many of the top-level blocks of `tail` can no longer change, and
    /// the UTF-8 length of their source.
    private func finishedChildren(_ children: [any Markup], in tail: String) -> (count: Int, length: Int) {
        var tail = tail
        let lineStarts = tail.withUTF8 { bytes in
            var starts = [0]
            for index in bytes.indices {
                let isReturn = bytes[index] == UInt8(ascii: "\r")
                let endsLine = bytes[index] == UInt8(ascii: "\n")
                    || isReturn && (index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "\n"))
                if endsLine { starts.append(index + 1) }
            }
            return starts
        }
        // A block the last line closed can open again as that line grows: "#"
        // is an empty heading after a paragraph, "#x" continues the
        // paragraph. So the last block that starts before the last line, and
        // every block after it, still change.
        let starts = children.compactMap { $0.range?.lowerBound.line }
        guard starts.count == children.count, let cut = starts.lastIndex(where: { $0 < lineStarts.count }), cut > 0 else {
            return (0, 0)
        }
        return (cut, lineStarts[starts[cut] - 1])
    }

    private func scanForWholeTextMarkers(_ source: inout String) {
        guard !parsesWholeText else { return }
        let start = max(0, scannedLength - 1)
        parsesWholeText = source.withUTF8 { bytes in
            var index = start
            while index < bytes.count {
                if bytes[index] == UInt8(ascii: "]"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: ":") { return true }
                index += 1
            }
            return false
        }
        scannedLength = source.utf8.count
    }
}

private func text(_ source: String, from start: Int = 0, to end: Int? = nil) -> String {
    var source = source
    return source.withUTF8 { String(decoding: UnsafeBufferPointer(rebasing: $0[start..<(end ?? $0.count)]), as: UTF8.self) }
}

private func hasUTF8Prefix(_ text: inout String, _ prefix: String) -> Bool {
    var prefix = prefix
    guard text.utf8.count >= prefix.utf8.count else { return false }
    if prefix.isEmpty { return true }
    return text.withUTF8 { text in
        prefix.withUTF8 { prefix in memcmp(text.baseAddress!, prefix.baseAddress!, prefix.count) == 0 }
    }
}
