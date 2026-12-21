import Foundation
import Markdown

/// The blocks of a message that is still arriving, parsed so that a finished
/// block is parsed once: streamdown's `parseMarkdownIntoBlocks` and memoized
/// blocks, which render again only the block that is still growing. A block
/// is a top-level child of the cmark document, so the result is always the
/// full parse of the text.
@MainActor
final class MarkdownStreamParser {
    private var options: MarkdownParseOptions?
    /// The text of the last call, to tell an extension from a new text.
    private var previous = ""
    /// The UTF-8 length of the source of `finished`, a prefix of `previous`
    /// that ends at a line start.
    private(set) var finishedLength = 0
    private var finished: [MarkdownBlock] = []
    /// How much of `previous` was scanned for `]:` and carriage returns.
    private var scannedLength = 0
    /// A link reference definition changes earlier blocks (swift-markdown
    /// also reads a footnote definition as one), and every definition holds
    /// `]:`. From the first `]:`, even one inside code, the whole text is
    /// parsed each time, as for a text that is not streaming.
    private(set) var parsesWholeText = false

    func parse(_ source: String, options: MarkdownParseOptions) -> (blocks: [MarkdownBlock], endsInOpenFence: Bool) {
        var source = source
        if options != self.options || !hasUTF8Prefix(&source, previous) {
            self.options = options
            finishedLength = 0
            finished = []
            scannedLength = 0
            parsesWholeText = false
        }
        previous = source
        scanForWholeTextMarkers(&source)
        if parsesWholeText {
            return parseMarkdownEndingInOpenFence(source, options: options)
        }
        let tail = source.withUTF8 { String(decoding: UnsafeBufferPointer(rebasing: $0[finishedLength...]), as: UTF8.self) }
        return parseTail(tail, options: options)
    }

    private func parseTail(_ tail: String, options: MarkdownParseOptions) -> (blocks: [MarkdownBlock], endsInOpenFence: Bool) {
        var tail = tail
        let document = Document(parsing: tail, options: .disableSmartOpts)
        let lineStarts = tail.withUTF8 { bytes in
            var starts = [0]
            for index in bytes.indices where bytes[index] == UInt8(ascii: "\n") {
                starts.append(index + 1)
            }
            return starts
        }
        let children = Array(document.children)
        // A block the last line closed can open again as that line grows: "#"
        // is an empty heading after a paragraph, "#x" continues the
        // paragraph. So the last block that starts before the last line, and
        // every block after it, still change.
        let starts = children.compactMap { $0.range?.lowerBound.line }
        var finishedCount = 0
        if starts.count == children.count, let cut = starts.lastIndex(where: { $0 < lineStarts.count }) {
            finishedCount = cut
        }
        // Source positions are relative to the tail, the text cmark parsed.
        let converter = MarkdownConverter(source: tail, options: options)
        let blocks = children.map { converter.block($0) }
        if finishedCount > 0 {
            finished += blocks[..<finishedCount].compactMap { $0 }
            finishedLength += lineStarts[starts[finishedCount] - 1]
        }
        let open = endsInOpenFence(document, source: tail)
        return (finished + blocks[finishedCount...].compactMap { $0 }, open)
    }

    private func scanForWholeTextMarkers(_ source: inout String) {
        guard !parsesWholeText else { return }
        let start = max(0, scannedLength - 1)
        parsesWholeText = source.withUTF8 { bytes in
            var index = start
            while index < bytes.count {
                let byte = bytes[index]
                // Lines end at "\n" alone in the block offsets above.
                if byte == UInt8(ascii: "\r") { return true }
                if byte == UInt8(ascii: "]"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: ":") { return true }
                index += 1
            }
            return false
        }
        scannedLength = source.utf8.count
    }
}

private func hasUTF8Prefix(_ text: inout String, _ prefix: String) -> Bool {
    var prefix = prefix
    guard text.utf8.count >= prefix.utf8.count else { return false }
    if prefix.isEmpty { return true }
    return text.withUTF8 { text in
        prefix.withUTF8 { prefix in memcmp(text.baseAddress!, prefix.baseAddress!, prefix.count) == 0 }
    }
}
