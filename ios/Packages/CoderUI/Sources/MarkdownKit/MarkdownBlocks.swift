import CoderModels
import Foundation
import Markdown

public struct MarkdownParseOptions: Hashable, Sendable {
    /// User messages keep single line breaks: a soft break becomes a line break instead of a space.
    public var preservesSoftBreaks: Bool

    public init(preservesSoftBreaks: Bool = false) {
        self.preservesSoftBreaks = preservesSoftBreaks
    }
}

public enum MarkdownInline: Hashable, Sendable {
    case text(String)
    case code(String)
    case emphasis([MarkdownInline])
    case strong([MarkdownInline])
    case strikethrough([MarkdownInline])
    case link(destination: String, children: [MarkdownInline])
    case image(alt: String, source: String)
    case lineBreak
}

public struct MarkdownListItem: Hashable, Sendable {
    /// nil for a normal item; true/false for a task list item ("- [x]" / "- [ ]").
    public var checkbox: Bool?
    /// The number written on an ordered item, set only when the list skips or
    /// reorders numbers ("1. 3. 4."). Otherwise the list counts from its start.
    public var number: Int?
    public var blocks: [MarkdownBlock]

    public init(checkbox: Bool? = nil, number: Int? = nil, blocks: [MarkdownBlock]) {
        self.checkbox = checkbox
        self.number = number
        self.blocks = blocks
    }
}

public enum MarkdownTableAlignment: Hashable, Sendable {
    case leading, center, trailing, none
}

public struct MarkdownTable: Hashable, Sendable {
    public var alignments: [MarkdownTableAlignment]
    public var header: [[MarkdownInline]]
    public var rows: [[[MarkdownInline]]]

    public init(alignments: [MarkdownTableAlignment], header: [[MarkdownInline]], rows: [[[MarkdownInline]]]) {
        self.alignments = alignments
        self.header = header
        self.rows = rows
    }
}

public indirect enum MarkdownBlock: Hashable, Sendable {
    case paragraph([MarkdownInline])
    case heading(level: Int, [MarkdownInline])
    /// Fenced or indented code. language is the info string's first word, nil when absent.
    case code(language: String?, text: String)
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case quote([MarkdownBlock])
    case table(MarkdownTable)
    case thematicBreak
}

public func parseMarkdown(
    _ source: String,
    options: MarkdownParseOptions = MarkdownParseOptions()
) -> [MarkdownBlock] {
    var limits = MarkdownLimits()
    return parseMarkdown(source, options: options, limits: &limits)
}

func parseMarkdown(_ source: String, options: MarkdownParseOptions, limits: inout MarkdownLimits) -> [MarkdownBlock] {
    let count = MarkdownNesting.delimiters(source)
    if count > MarkdownNesting.maxDelimiters { return [.paragraph([.text(source)])] }
    let start = limits
    let parse: @Sendable () -> [MarkdownConverter.Child] = {
        MarkdownConverter(source: source, options: options, limits: start)
            .children(Document(parsing: source, options: .disableSmartOpts))
    }
    let children = count > MarkdownNesting.shallowDelimiters ? MarkdownNesting.onDeepStack(parse) : parse()
    limits = children.last?.limits ?? start
    return children.compactMap(\.block)
}

/// What a message has left (DECISIONS P97). Layout on the main thread takes longer with each block
/// and span, and much longer with many of them.
struct MarkdownLimits: Hashable, Sendable {
    /// Blocks and spans. Negative once the rest shows as it was written.
    var pieces = 2_000
    var links = 500

    var isOver: Bool { pieces < 0 }
}

/// Whether the last block of `document`, parsed from `source`, is a fenced
/// code block whose closing fence has not arrived yet: streamdown's
/// `isIncomplete`, which holds for the last block of a streaming message only.
func endsInOpenFence(_ document: Document, source: String) -> Bool {
    guard document.childCount > 0,
          let last = document.child(at: document.childCount - 1) as? CodeBlock, let range = last.range
    else {
        return false
    }
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    guard range.lowerBound.line >= 1, range.lowerBound.line <= lines.count,
          let opening = codeFence(lines[range.lowerBound.line - 1])
    else { return false }
    let lastLine = min(range.upperBound.line, lines.count)
    guard lastLine > range.lowerBound.line, let closing = codeFence(lines[lastLine - 1]) else { return true }
    let closes = closing.marker == opening.marker && closing.length >= opening.length && closing.info == ""
    return !closes
}

/// A fence line: up to three spaces, then three or more backticks or tildes,
/// then the info string (CommonMark 4.5).
private func codeFence(_ line: Substring) -> (marker: Character, length: Int, info: String)? {
    let indent = line.prefix { $0 == " " }.count
    guard indent <= 3 else { return nil }
    let rest = line.dropFirst(indent)
    guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
    let length = rest.prefix { $0 == marker }.count
    guard length >= 3 else { return nil }
    return (marker, length, rest.dropFirst(length).trimmingCharacters(in: .whitespaces))
}

private let maxTableCells = 5_000
private let minTableCellsForSourceCheck = 100

/// Converts the cmark tree of `source` to blocks. `source` is the text that
/// was parsed, so source positions index it.
struct MarkdownConverter {
    /// A top-level child of the document, with the limits after it.
    struct Child: Sendable {
        let block: MarkdownBlock?
        let limits: MarkdownLimits
    }

    private final class Left {
        var limits: MarkdownLimits
        init(_ limits: MarkdownLimits) { self.limits = limits }
    }

    let options: MarkdownParseOptions
    let source: MarkdownSourceText
    private let left: Left

    init(source: String, options: MarkdownParseOptions, limits: MarkdownLimits = MarkdownLimits()) {
        self.options = options
        self.source = MarkdownSourceText(source)
        left = Left(limits)
    }

    /// From the child that goes over the limit, the rest is one last child as it was written.
    func children(_ document: Document) -> [Child] {
        var result: [Child] = []
        for node in document.children {
            left.limits.pieces -= pieces(in: node, limit: max(0, left.limits.pieces))
            if left.limits.isOver, let line = node.range?.lowerBound.line {
                result.append(Child(block: markdownAsWritten(source.text(fromLine: line)), limits: left.limits))
                break
            }
            let block = block(node)
            result.append(Child(block: block, limits: left.limits))
        }
        return result
    }

    /// The blocks and spans of `node`, counted until there are more than `limit`.
    private func pieces(in node: any Markup, limit: Int) -> Int {
        var stack = [node], count = 0
        while count <= limit, let node = stack.popLast() {
            switch node {
            // A code block takes as long as about four other blocks.
            case is CodeBlock: count += 4
            case let table as Table where oversizedSource(table) != nil:
                count += 4
                continue
            // A table has its own limit.
            case is Text, is SoftBreak, is Table.Head, is Table.Body, is Table.Row, is Table.Cell: break
            default: count += 1
            }
            stack.append(contentsOf: node.children)
        }
        return count
    }

    /// The source of a table with too many cells, which shows as code.
    private func oversizedSource(_ table: Table) -> String? {
        let cells = table.columnAlignments.count * (table.body.childCount + 1)
        guard cells > minTableCellsForSourceCheck, let lines = source.lines(table.range),
              // An honest table has at least one byte per cell. Its source stays readable.
              cells > maxTableCells || cells > lines.utf8.count else { return nil }
        return lines
    }

    func blocks(_ markup: any Markup, depth: Int = 0) -> [MarkdownBlock] {
        markup.children.compactMap { block($0, depth: depth) }
    }

    func block(_ node: any Markup, depth: Int = 0) -> MarkdownBlock? {
        if depth >= MarkdownNesting.maxBlocks, node is BlockQuote || node is OrderedList || node is UnorderedList {
            return .paragraph([.text(plainText(node))])
        }
        switch node {
        case let paragraph as Paragraph:
            return .paragraph(inlineContent(paragraph))
        case let heading as Heading:
            return .heading(level: heading.level, inlineContent(heading))
        case let codeBlock as CodeBlock:
            return .code(language: codeLanguage(codeBlock), text: droppingLastNewline(codeBlock.code))
        case let list as OrderedList:
            return .list(ordered: true, start: Int(list.startIndex), items: listItems(list, ordered: true, depth: depth))
        case let list as UnorderedList:
            return .list(ordered: false, start: 1, items: listItems(list, ordered: false, depth: depth))
        case let quote as BlockQuote:
            return .quote(blocks(quote, depth: depth + 1))
        case let table as Table:
            if let source = oversizedSource(table) { return .code(language: nil, text: droppingLastNewline(source)) }
            return .table(convertTable(table))
        case is ThematicBreak:
            return .thematicBreak
        case let htmlBlock as HTMLBlock:
            return .paragraph([.text(droppingLastNewline(htmlBlock.rawHTML))])
        default:
            let text = node.format().trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : .paragraph([.text(text)])
        }
    }

    private func listItems(_ list: any Markup, ordered: Bool, depth: Int = 0) -> [MarkdownListItem] {
        var items = list.children.map { child in
            if let item = child as? ListItem {
                let checkbox: Bool?
                switch item.checkbox {
                case .checked: checkbox = true
                case .unchecked: checkbox = false
                case .none: checkbox = nil
                }
                return MarkdownListItem(checkbox: checkbox, blocks: blocks(item, depth: depth + 1))
            }
            return MarkdownListItem(blocks: [block(child, depth: depth + 1) ?? .paragraph([])])
        }
        if ordered, let numbers = writtenNumbers(list) {
            for index in items.indices { items[index].number = numbers[index] }
        }
        return items
    }

    /// The number written on each item (`remarkLiteralListNumbers` in
    /// `chatMarkdown.ts`). cmark keeps only the first, as the start, so
    /// "1. 3. 4." would count 1, 2, 3. Nil when the list repeats its first
    /// number ("1. 1. 1." asks for counting) or already counts up from it.
    private func writtenNumbers(_ list: any Markup) -> [Int]? {
        var numbers: [Int] = []
        for child in list.children {
            guard let item = child as? ListItem, let number = source.writtenNumber(item) else { return nil }
            numbers.append(number)
        }
        guard let first = numbers.first else { return nil }
        let isRepeated = numbers.allSatisfy { $0 == first }
        let isSequential = numbers.enumerated().allSatisfy { $0.element == first + $0.offset }
        return isRepeated || isSequential ? nil : numbers
    }

    private func convertTable(_ table: Table) -> MarkdownTable {
        let alignments: [MarkdownTableAlignment] = table.columnAlignments.map { alignment in
            switch alignment {
            case .left: return .leading
            case .center: return .center
            case .right: return .trailing
            case .none: return .none
            }
        }
        let header: [[MarkdownInline]] = table.head.cells.map { inlineContent($0) }
        let rows: [[[MarkdownInline]]] = table.body.rows.map { row in
            row.cells.map { inlineContent($0) }
        }
        return MarkdownTable(alignments: alignments, header: header, rows: rows)
    }

    /// Text outside links gets autolink literals. cmark splits text at unmatched
    /// delimiters, escapes and entities, so adjacent text joins first.
    private func inlineContent(_ markup: any Markup, inLink: Bool = false, depth: Int = 0) -> [MarkdownInline] {
        var inlines: [MarkdownInline] = []
        var text = ""
        func flushText() {
            guard !text.isEmpty else { return }
            inlines += inLink ? [.text(text)] : autolinkLiterals(text).flatMap { inline in
                guard case .link(_, let children) = inline else { return [inline] }
                return takeLink() ? [inline] : children
            }
            text = ""
        }
        func appendChildren(of markup: any Markup, depth: Int) {
            for child in markup.children {
                if let plain = child as? Text {
                    text += plain.string
                } else if child is SoftBreak, !options.preservesSoftBreaks {
                    text += " "
                } else if let strikethrough = child as? Strikethrough, source.opensWithSingleTilde(strikethrough) {
                    // A single tilde means "about" (~5 min) or a range (10~15)
                    // in chat, so only ~~double tildes~~ strike text (remark-gfm
                    // `singleTilde: false` in `chatMarkdown.ts`). cmark has no
                    // such option.
                    text += "~"
                    if depth + 1 >= MarkdownNesting.maxInlines {
                        text += plainText(strikethrough)
                    } else {
                        appendChildren(of: strikethrough, depth: depth + 1)
                    }
                    text += "~"
                } else if child is Link, left.limits.links == 0 {
                    appendChildren(of: child, depth: depth + 1)
                } else {
                    flushText()
                    if let inline = convertInline(child, inLink: inLink, depth: depth) { inlines.append(inline) }
                }
            }
        }
        appendChildren(of: markup, depth: depth)
        flushText()
        return mergeTexts(inlines)
    }

    private func takeLink() -> Bool {
        guard left.limits.links > 0 else { return false }
        left.limits.links -= 1
        return true
    }

    private func convertInline(_ node: any Markup, inLink: Bool, depth: Int = 0) -> MarkdownInline? {
        if depth >= MarkdownNesting.maxInlines, node is Emphasis || node is Strong || node is Strikethrough || node is Link {
            return .text(plainText(node))
        }
        switch node {
        case let code as InlineCode:
            return .code(code.code)
        case let emphasis as Emphasis:
            return .emphasis(inlineContent(emphasis, inLink: inLink, depth: depth + 1))
        case let strong as Strong:
            return .strong(inlineContent(strong, inLink: inLink, depth: depth + 1))
        case let strikethrough as Strikethrough:
            return .strikethrough(inlineContent(strikethrough, inLink: inLink, depth: depth + 1))
        case let link as Link:
            _ = takeLink()
            return .link(destination: link.destination ?? "", children: inlineContent(link, inLink: true, depth: depth + 1))
        case let image as Image:
            let alt = hasDeepChildren(image) ? plainText(image) : image.plainText
            return .image(alt: alt, source: image.source ?? "")
        case is SoftBreak, is LineBreak:
            return .lineBreak
        case let html as InlineHTML:
            return .text(html.rawHTML)
        default:
            return .text(node.format())
        }
    }
}

/// The UTF-8 bytes of a parsed text, read at cmark source positions (1-based
/// lines, columns counted in UTF-8 bytes) for what the tree drops: which
/// delimiter opened a strikethrough and the number written on a list item.
final class MarkdownSourceText {
    private let text: String
    private lazy var bytes = Array(text.utf8)
    /// Lines end where cmark ends them: at "\n", "\r\n" or "\r".
    private lazy var lineStarts: [Int] = {
        var starts = [0]
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == UInt8(ascii: "\r"), index < bytes.count, bytes[index] == UInt8(ascii: "\n") { index += 1 }
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { starts.append(index) }
        }
        return starts
    }()

    init(_ text: String) {
        self.text = text
    }

    func opensWithSingleTilde(_ strikethrough: Strikethrough) -> Bool {
        let tilde = UInt8(ascii: "~")
        if let start = strikethrough.range?.lowerBound {
            return byte(at: start) == tilde && byte(at: start, offset: 1) != tilde
        }
        // cmark gives no range to a span that crosses a line break, but its
        // first child starts right after the opening delimiter.
        guard let first = strikethrough.child(at: 0)?.range?.lowerBound else { return false }
        return byte(at: first, offset: -1) == tilde && byte(at: first, offset: -2) != tilde
    }

    /// The digits of an ordered list item's marker, where its range starts.
    func writtenNumber(_ item: ListItem) -> Int? {
        guard let start = item.range?.lowerBound else { return nil }
        var number = 0
        var length = 0
        // CommonMark list numbers have at most nine digits.
        while length < 9, let digit = byte(at: start, offset: length), (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(digit) {
            number = number * 10 + Int(digit - UInt8(ascii: "0"))
            length += 1
        }
        return length > 0 ? number : nil
    }

    func lines(_ range: SourceRange?) -> String? {
        guard let range, range.lowerBound.line >= 1, range.upperBound.line <= lineStarts.count else { return nil }
        let start = lineStarts[range.lowerBound.line - 1]
        let end = range.upperBound.line < lineStarts.count ? lineStarts[range.upperBound.line] : bytes.count
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }

    func text(fromLine line: Int) -> String {
        guard line >= 1, line <= lineStarts.count else { return text }
        return String(decoding: bytes[lineStarts[line - 1]...], as: UTF8.self)
    }

    private func byte(at location: SourceLocation, offset: Int = 0) -> UInt8? {
        guard location.line >= 1, location.line <= lineStarts.count, location.column >= 1 else { return nil }
        let lineStart = lineStarts[location.line - 1]
        let index = lineStart + location.column - 1 + offset
        let lineEnd = location.line < lineStarts.count ? lineStarts[location.line] : bytes.count
        return index >= lineStart && index < lineEnd ? bytes[index] : nil
    }
}

private func plainText(_ root: any Markup) -> String {
    var stack: [any Markup] = [root], result = ""
    while let node = stack.popLast() {
        if node is BlockMarkup, !result.isEmpty, result.last?.isWhitespace == false {
            result += " "
        }
        if let text = node as? Text { result += text.string }
        else if let code = node as? InlineCode { result += code.code }
        else if let code = node as? CodeBlock { result += code.code }
        else if let html = node as? HTMLBlock { result += html.rawHTML }
        else if let html = node as? InlineHTML { result += html.rawHTML }
        else if node is SoftBreak || node is LineBreak { result += " " }
        stack.append(contentsOf: node.children.reversed())
    }
    while result.last?.isWhitespace == true { result.removeLast() }
    return result
}

private func hasDeepChildren(_ root: any Markup) -> Bool {
    var stack = [(root, 0)]
    while let (node, depth) = stack.popLast() {
        if depth >= MarkdownNesting.maxInlines { return true }
        stack.append(contentsOf: node.children.map { ($0, depth + 1) })
    }
    return false
}

private func mergeTexts(_ inlines: [MarkdownInline]) -> [MarkdownInline] {
    var result: [MarkdownInline] = []
    for inline in inlines {
        if case .text(let text) = inline, case .text(let last)? = result.last {
            result[result.count - 1] = .text(last + text)
        } else {
            result.append(inline)
        }
    }
    return result
}

/// Formatted text can hide characters, and so can code, where they are marked.
func markdownAsWritten(_ source: String) -> MarkdownBlock {
    .paragraph([.text(HiddenCharacters.shown(source.trimmingTrailingWhitespace, isFile: false))])
}

private func codeLanguage(_ codeBlock: CodeBlock) -> String? {
    guard let info = codeBlock.language else { return nil }
    let first = info.split(whereSeparator: { $0.isWhitespace }).first
    return first.map(String.init)
}

private func droppingLastNewline(_ text: String) -> String {
    text.hasSuffix("\n") ? String(text.dropLast()) : text
}
