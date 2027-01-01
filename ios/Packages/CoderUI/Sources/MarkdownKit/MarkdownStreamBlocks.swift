import Foundation
import Markdown

private nonisolated struct ParsedTail: Sendable {
    let isCode: [Bool], starts: [Int], lastLine: Int
    let converted: [MarkdownConverter.Child], endsInOpenFence: Bool
    /// The child from which the rest shows as it was written.
    let over: Int?

    init(_ tail: String, options: MarkdownParseOptions, limits: MarkdownLimits) {
        let document = Document(parsing: tail, options: .disableSmartOpts)
        let children = Array(document.children)
        let lines = lineStarts(tail)
        starts = children.compactMap { $0.range.map { lines[$0.lowerBound.line - 1] } }
        lastLine = lines[lines.count - 1]
        converted = MarkdownConverter(source: tail, options: options, limits: limits).children(document)
        over = converted.last?.limits.isOver == true ? converted.count - 1 : nil
        isCode = children.map { $0 is CodeBlock }
        endsInOpenFence = over == nil && MarkdownKit.endsInOpenFence(document, source: tail)
    }
}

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
    /// What `finished` leaves. Once it is over, everything after `finished` shows as it was written.
    private var limits = MarkdownLimits()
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
            limits = MarkdownLimits()
            finishedSource = ""
            scannedLength = 0
            parsesWholeText = false
        }
        previous = source
        scanForWholeTextMarkers(&source)

        let tail = text(source, from: finishedLength)
        if limits.isOver { return (finished + [markdownAsWritten(tail)], false) }
        let delimiters = MarkdownNesting.delimiters(tail)
        if delimiters > MarkdownNesting.maxDelimiters {
            if parsesWholeText { return ([.paragraph([.text(source)])], false) }
            return (finished + [.paragraph([.text(tail)])], false)
        }
        let parsed = delimiters <= MarkdownNesting.shallowDelimiters
            ? ParsedTail(tail, options: options, limits: limits)
            : MarkdownNesting.onDeepStack { [limits] in ParsedTail(tail, options: options, limits: limits) }
        var cut = finishedChildren(parsed.isCode.count, starts: parsed.starts, lastLine: parsed.lastLine)
        let over = parsesWholeText ? nil : parsed.over.flatMap { $0 <= cut.count ? $0 : nil }
        if let over { cut = (over, over > 0 ? parsed.starts[over] : 0) }
        if cut.count > 0 {
            let source = text(tail, to: cut.length)
            let repaired = repairing(tail, parsed.isCode[..<cut.count], starts: parsed.starts, in: 0..<cut.length, finished: true)
            finishedSource += repaired
            finishedLength += cut.length
            if !parsesWholeText {
                if repaired == source {
                    finished += parsed.converted[..<cut.count].compactMap(\.block)
                    limits = parsed.converted[cut.count - 1].limits
                } else {
                    finished += parseMarkdown(repaired, options: options, limits: &limits)
                }
            }
        }
        if over != nil {
            limits.pieces = -1
            return (finished + [markdownAsWritten(text(source, from: finishedLength))], false)
        }
        let growing = text(tail, from: cut.length)
        let repaired = repairing(tail, parsed.isCode[cut.count...], starts: parsed.starts, in: cut.length..<tail.utf8.count, finished: false)
        let blocks = if parsesWholeText {
            parseMarkdown(finishedSource + repaired, options: options)
        } else if repaired == growing {
            finished + parsed.converted[cut.count...].compactMap(\.block)
        } else {
            finished + parseGrowing(repaired, options: options)
        }
        return (blocks, parsed.endsInOpenFence)
    }

    private func parseGrowing(_ source: String, options: MarkdownParseOptions) -> [MarkdownBlock] {
        var limits = limits
        return parseMarkdown(source, options: options, limits: &limits)
    }

    /// How many of the top-level blocks can no longer change, and the UTF-8
    /// length of their source.
    ///
    /// A block the last line closed can open again as that line grows: "#"
    /// is an empty heading after a paragraph, "#x" continues the paragraph.
    /// So the last block that starts before the last line, and every block
    /// after it, still change.
    private func finishedChildren(_ count: Int, starts: [Int], lastLine: Int) -> (count: Int, length: Int) {
        guard starts.count == count, let cut = starts.lastIndex(where: { $0 < lastLine }), cut > 0 else {
            return (0, 0)
        }
        return (cut, starts[cut])
    }

    /// The source of `isCode`, `range` of `tail`, repaired around its code
    /// blocks: remend protects only backtick fences, and would add its
    /// markers and escapes to other code.
    private func repairing(
        _ tail: String, _ isCode: ArraySlice<Bool>, starts: [Int], in range: Range<Int>, finished: Bool
    ) -> String {
        guard starts.count >= isCode.endIndex, isCode.contains(true) else {
            return repair(text(tail, from: range.lowerBound, to: range.upperBound), finished)
        }
        var result = ""
        var from = range.lowerBound
        for index in isCode.indices {
            let isLast = index == isCode.endIndex - 1
            let code = isCode[index]
            guard isLast || isCode[index + 1] != code else { continue }
            let end = isLast ? range.upperBound : starts[index + 1]
            let run = text(tail, from: from, to: end)
            result += code ? run : repair(run, finished || !isLast)
            from = end
        }
        return result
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

/// The UTF-8 offset of each line, which ends as cmark's do.
private func lineStarts(_ text: String) -> [Int] {
    var text = text
    return text.withUTF8 { bytes in
        var starts = [0]
        for index in bytes.indices {
            let isReturn = bytes[index] == UInt8(ascii: "\r")
            let endsLine = bytes[index] == UInt8(ascii: "\n")
                || isReturn && (index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "\n"))
            if endsLine { starts.append(index + 1) }
        }
        return starts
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
