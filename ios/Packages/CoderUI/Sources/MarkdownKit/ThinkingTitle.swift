import Foundation
import Markdown

public struct ThinkingDisclosureDisplay: Hashable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

private let previewTitleMaxGraphemes = 100
// The web bound slices by UTF-16 code unit count at a grapheme boundary, not
// by grapheme count, so an astral-plane character straddling the bound is cut.
private let parsedSourceMaxLength = previewTitleMaxGraphemes * 4

private struct LineRange {
    let line: Substring
    let start: String.Index
    let end: String.Index
    let nextStart: String.Index
}

private struct HeadingMatch {
    let text: String
    let start: String.Index
    let end: String.Index
}

private struct FenceMarker: Equatable {
    let character: Character
    let length: Int
    let runEnd: String.Index
}

private struct ThinkingDisplayKey: Hashable, Sendable {
    var text: String
    var defaultTitle: String
}

/// Finished blocks render again with every change to their row, so their
/// displays are kept. A streaming block's text changes every frame.
private let finishedThinkingDisplays = RecentCache<ThinkingDisplayKey, ThinkingDisclosureDisplay>(capacity: 32)

/// Port of getThinkingDisclosureDisplay from thinkingTitle.ts:314-335.
public func thinkingDisclosureDisplay(
    _ text: String,
    isStreaming: Bool,
    defaultTitle: String = "Thinking"
) -> ThinkingDisclosureDisplay {
    guard !isStreaming else { return deriveThinkingDisclosureDisplay(text, isStreaming: true, defaultTitle: defaultTitle) }
    let key = ThinkingDisplayKey(text: text, defaultTitle: defaultTitle)
    if let display = finishedThinkingDisplays[key] { return display }
    let display = deriveThinkingDisclosureDisplay(text, isStreaming: false, defaultTitle: defaultTitle)
    finishedThinkingDisplays[key] = display
    return display
}

private func deriveThinkingDisclosureDisplay(
    _ text: String,
    isStreaming: Bool,
    defaultTitle: String
) -> ThinkingDisclosureDisplay {
    if let heading = getFirstHeading(text) {
        return ThinkingDisclosureDisplay(
            title: "\(defaultTitle) about \(lowercaseSentenceStart(heading.text))",
            body: removeHeading(text, heading)
        )
    }

    let preview = getPreviewTitle(text, isStreaming: isStreaming)
    if preview.isEmpty {
        return ThinkingDisclosureDisplay(title: defaultTitle, body: text)
    }
    return ThinkingDisclosureDisplay(title: preview, body: text)
}

/// A parsed preview and the text cmark read, whose bytes tell a single-tilde
/// span from a strikethrough.
private struct PreviewDocument {
    let document: Document
    let source: MarkdownSourceText
}

private func parsePreviewDocument(_ markdown: String) -> PreviewDocument {
    let escaped = escapeFootnoteSyntax(markdown)
    return PreviewDocument(document: Document(parsing: escaped, options: [.disableSmartOpts]), source: MarkdownSourceText(escaped))
}

private func parseHeadingCandidate(_ markdown: String) -> PreviewDocument? {
    markdown.utf16.count > parsedSourceMaxLength || MarkdownNesting.delimiters(markdown) > MarkdownNesting.shallowDelimiters ? nil : parsePreviewDocument(markdown)
}

// swift-markdown reads "[^label]" as a link reference and "[^label]: url" as
// a link reference definition, while remark treats both as footnote syntax.
// Escaping the brackets makes them literal text, which then renders like the
// web's footnote reference "[^label]" and its definition body.
private func escapeFootnoteSyntax(_ markdown: String) -> String {
    guard markdown.contains("[^") else { return markdown }
    var result = ""
    var activeFence: FenceMarker?
    for lineRange in getLines(markdown) {
        let line = lineRange.line
        let transformed: String
        if let fence = activeFence {
            if isClosingFence(line, fence) {
                activeFence = nil
            }
            transformed = String(line)
        } else if let opening = getFenceMarker(line) {
            activeFence = opening
            transformed = String(line)
        } else {
            transformed = escapeFootnoteReferences(line)
        }
        result += transformed
        if lineRange.nextStart > lineRange.end {
            result += markdown[lineRange.end..<lineRange.nextStart]
        }
    }
    return result
}

private func escapeFootnoteReferences(_ line: Substring) -> String {
    let text = String(line)
    guard text.contains("[^") else { return text }
    var result = ""
    var index = text.startIndex
    while index < text.endIndex {
        let character = text[index]
        if character == "`" {
            let spanEnd = skipCodeSpan(from: index, in: text)
            result += text[index..<spanEnd]
            index = spanEnd
        } else if character == "[", text[index...].hasPrefix("[^"),
                  let close = text[index...].firstIndex(of: "]"),
                  close > text.index(after: index)
        {
            result += "\\[\(text[text.index(after: index)..<close])\\]"
            index = text.index(after: close)
        } else {
            result += String(character)
            index = text.index(after: index)
        }
    }
    return result
}

private func getPlainText(_ node: any Markup, in source: MarkdownSourceText) -> String {
    getNodeText(node, source)
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
}

private func getNodeText(_ node: any Markup, _ source: MarkdownSourceText) -> String {
    switch node {
    case let image as Image:
        return image.plainText
    case is LineBreak, is SoftBreak:
        return " "
    case let paragraph as Paragraph:
        return stripFootnoteDefinitionLabel(paragraph.children.map { getNodeText($0, source) }.joined())
    case let list as ListItemContainer:
        return getListText(list, source)
    case let text as Text:
        return text.string
    case let code as InlineCode:
        return code.code
    case let html as InlineHTML:
        return html.rawHTML
    case let codeBlock as CodeBlock:
        return codeBlock.code
    case let strikethrough as Strikethrough where source.opensWithSingleTilde(strikethrough):
        // Only ~~double tildes~~ strike text in chat (`chatMarkdown.ts`).
        return "~\(strikethrough.children.map { getNodeText($0, source) }.joined())~"
    default:
        let separator = isPhrasingParent(node) ? "" : " "
        return node.children.map { getNodeText($0, source) }.joined(separator: separator)
    }
}

// swift-markdown has no footnote nodes, so a footnote definition parses as a
// paragraph whose text still carries the "[^label]: " marker that remark
// strips. Dropping the marker here matches the web preview text.
private func stripFootnoteDefinitionLabel(_ text: String) -> String {
    guard text.hasPrefix("[^"),
          let match = text.firstMatch(of: /^\[\^[^\]\n]+\]:[ \t]+/)
    else { return text }
    return String(text[match.range.upperBound...])
}

private func getListText(_ list: any ListItemContainer, _ source: MarkdownSourceText) -> String {
    let ordered = list is OrderedList
    let start = (list as? OrderedList).map { Int($0.startIndex) } ?? 1
    var parts: [String] = []
    for (index, item) in list.children.enumerated() {
        let marker = ordered ? "\(start + index)." : "-"
        let checkbox: String
        if let listItem = item as? ListItem {
            switch listItem.checkbox {
            case .checked: checkbox = "[x] "
            case .unchecked: checkbox = "[ ] "
            case .none: checkbox = ""
            }
        } else {
            checkbox = ""
        }
        parts.append("\(marker) \(checkbox)\(getNodeText(item, source))")
    }
    return parts.joined(separator: " ")
}

private func isPhrasingParent(_ node: any Markup) -> Bool {
    node is Paragraph || node is Heading || node is Emphasis || node is Strong
        || node is Strikethrough || node is Link || node is Table.Cell
}

private func getLines(_ text: String) -> [LineRange] {
    var lines: [LineRange] = []
    var index = text.startIndex
    while index < text.endIndex {
        var lineEnd = index
        while lineEnd < text.endIndex, text[lineEnd] != "\r", text[lineEnd] != "\n" {
            lineEnd = text.index(after: lineEnd)
        }
        var next = lineEnd
        if next < text.endIndex {
            if text[next] == "\r" {
                next = text.index(after: next)
                if next < text.endIndex, text[next] == "\n" {
                    next = text.index(after: next)
                }
            } else {
                next = text.index(after: next)
            }
        }
        lines.append(LineRange(line: text[index..<lineEnd], start: index, end: lineEnd, nextStart: next))
        index = next
    }
    return lines
}

private func getFenceMarker(_ line: Substring) -> FenceMarker? {
    var index = line.startIndex
    var spaces = 0
    while index < line.endIndex, line[index] == " ", spaces < 3 {
        index = line.index(after: index)
        spaces += 1
    }
    guard index < line.endIndex, line[index] == "`" || line[index] == "~" else { return nil }
    let character = line[index]
    var length = 0
    while index < line.endIndex, line[index] == character {
        index = line.index(after: index)
        length += 1
    }
    guard length >= 3 else { return nil }
    return FenceMarker(character: character, length: length, runEnd: index)
}

private func isClosingFence(_ line: Substring, _ marker: FenceMarker) -> Bool {
    guard let open = getFenceMarker(line),
          open.character == marker.character,
          open.length >= marker.length
    else { return false }
    return line[open.runEnd...].allSatisfy { $0 == " " || $0 == "\t" }
}

private func isATXHeadingLine(_ line: Substring) -> Bool {
    var index = line.startIndex
    var spaces = 0
    while index < line.endIndex, line[index] == " ", spaces < 3 {
        index = line.index(after: index)
        spaces += 1
    }
    var hashes = 0
    while index < line.endIndex, line[index] == "#", hashes < 6 {
        index = line.index(after: index)
        hashes += 1
    }
    guard hashes >= 1 else { return false }
    return index == line.endIndex || line[index] == " " || line[index] == "\t"
}

private func getSetextUnderlineCharacter(_ line: Substring) -> Character? {
    var index = line.startIndex
    var spaces = 0
    while index < line.endIndex, line[index] == " ", spaces < 3 {
        index = line.index(after: index)
        spaces += 1
    }
    guard index < line.endIndex, line[index] == "=" || line[index] == "-" else { return nil }
    let character = line[index]
    index = line.index(after: index)
    while index < line.endIndex, line[index] == character {
        index = line.index(after: index)
    }
    guard line[index...].allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
    return character
}

/// `followsText`: whether a line before this one holds more than
/// whitespace.
private func getParagraphHeadingText(
    _ lines: [LineRange],
    _ index: Int,
    followsText: Bool
) -> String? {
    if followsText {
        return nil
    }
    let lineRange = lines[index]

    guard let preview = parseHeadingCandidate(String(lineRange.line)),
          let paragraph = preview.document.child(at: 0) as? Paragraph
    else { return nil }

    let children = Array(paragraph.children)
    let isEmphasized = children.count == 1 && children[0] is Strong
    let nextLine = index + 1 < lines.count ? lines[index + 1] : nil
    let hasBody = lines.dropFirst(index + 1).contains {
        !$0.line.trimmingCharacters(in: .whitespaces).isEmpty
    }
    if (nextLine == nil || !nextLine!.line.trimmingCharacters(in: .whitespaces).isEmpty || !hasBody),
       !isEmphasized {
        return nil
    }

    let headingSource: any Markup = isEmphasized ? children[0] : paragraph
    let heading = getPlainText(headingSource, in: preview.source)
    if heading.isEmpty {
        return nil
    }

    let wordCount = heading.split(whereSeparator: { $0.isWhitespace }).count
    if heading.utf16.count > 96 || wordCount > 12 || heading.last.map({ ".!?".contains($0) }) == true {
        return nil
    }

    if startsWithLowercaseLetter(heading) || startsWithFirstPersonPronoun(heading) {
        return nil
    }

    return heading
}

private func getFirstHeading(_ text: String) -> HeadingMatch? {
    var activeFence: FenceMarker?
    var setextCandidate: LineRange?
    let lines = getLines(text)
    var followsText = false

    for (index, lineRange) in lines.enumerated() {
        let line = lineRange.line
        // Checking one line at a time keeps the scan linear.
        defer {
            if !followsText, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { followsText = true }
        }
        if let fence = activeFence {
            if isClosingFence(line, fence) {
                activeFence = nil
            }
            continue
        }

        if let openingFence = getFenceMarker(line) {
            activeFence = openingFence
            setextCandidate = nil
            continue
        }

        if isATXHeadingLine(line) {
            guard let root = parseHeadingCandidate(String(line)) else {
                return nil
            }
            let heading = getPlainText(root.document, in: root.source)
            if !heading.isEmpty {
                return HeadingMatch(text: heading, start: lineRange.start, end: lineRange.nextStart)
            }
        }

        if let paragraphHeading = getParagraphHeadingText(lines, index, followsText: followsText) {
            return HeadingMatch(text: paragraphHeading, start: lineRange.start, end: lineRange.nextStart)
        }

        if let candidate = setextCandidate, getSetextUnderlineCharacter(line) != nil {
            let candidateLine = String(candidate.line)
            let underline = String(line.trimmingCharacters(in: .whitespaces).prefix(3))
            let cut = sliceAtGraphemeBoundary(
                candidateLine,
                parsedSourceMaxLength - underline.utf16.count - 1
            )
            let candidateSource = "\(cut)\n\(underline)"
            if MarkdownNesting.delimiters(candidateSource) <= MarkdownNesting.shallowDelimiters {
                let parsed = parsePreviewDocument(candidateSource)
                if let block = parsed.document.child(at: 0), block is Heading {
                    if cut != candidateLine { return nil }
                    let heading = getPlainText(block, in: parsed.source)
                    if !heading.isEmpty { return HeadingMatch(text: heading, start: candidate.start, end: lineRange.nextStart) }
                }
            }
        }

        setextCandidate = line.trimmingCharacters(in: .whitespaces).isEmpty ? nil : lineRange
    }

    return nil
}

private func lowercaseSentenceStart(_ text: String) -> String {
    var index = text.startIndex
    while index < text.endIndex, text[index].isASCII, text[index].isLetter {
        index = text.index(after: index)
    }
    let run = text[..<index]
    guard run.count >= 2,
          let first = run.first,
          first.isUppercase,
          run.dropFirst().allSatisfy({ $0.isLowercase }),
          index == text.endIndex || !isWordCharacter(text[index])
    else { return text }
    return first.lowercased() + String(text[text.index(after: text.startIndex)...])
}

private func startsWithLowercaseLetter(_ text: String) -> Bool {
    guard let scalar = text.unicodeScalars.first else { return false }
    return scalar.value >= 0x61 && scalar.value <= 0x7A
}

private func startsWithFirstPersonPronoun(_ text: String) -> Bool {
    let prefixes = ["I", "I'm", "I’m", "We", "We're", "We’re", "Let's", "Let’s"]
    for prefix in prefixes {
        if text.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count)
            if rest.isEmpty || !isWordCharacter(rest.first!) {
                return true
            }
        }
    }
    return false
}

private func isWordCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || character == "_"
}

private func removeHeading(_ text: String, _ heading: HeadingMatch) -> String {
    let beforeHeading = String(text[..<heading.start])
    let body = beforeHeading + String(text[heading.end...])
    if !beforeHeading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return body
    }
    return String(body.drop(while: { $0.isWhitespace }))
}

private func isHeadingInProgress(_ text: String) -> Bool {
    let trimmed = text.drop(while: { $0.isWhitespace })
    for marker in ["**", "__"] {
        if trimmed.hasPrefix(marker) {
            let rest = trimmed.dropFirst(2)
            return !rest.contains("\n") && !rest.contains("\r") && !rest.contains(marker)
        }
    }
    return false
}

private func getPreviewTitle(_ text: String, isStreaming: Bool) -> String {
    if isStreaming && isHeadingInProgress(text) {
        return ""
    }
    let source = sliceAtGraphemeBoundary(text, parsedSourceMaxLength)
    let isSourceCut = source.utf16.count < text.utf16.count
    let repaired = isStreaming || isSourceCut ? repairStreamSource(source) : source
    guard MarkdownNesting.delimiters(repaired) <= MarkdownNesting.shallowDelimiters else { return "" }
    let parsed = parsePreviewDocument(repaired)
    let preview = getPlainText(parsed.document, in: parsed.source)
    let title = String(preview.prefix(previewTitleMaxGraphemes))
    if preview.isEmpty || (title == preview && !isSourceCut) {
        return preview
    }
    return trimEnd(title) + "…"
}

private func sliceAtGraphemeBoundary(_ text: String, _ maxCodeUnits: Int) -> String {
    var units = 0
    var end = text.startIndex
    while end < text.endIndex {
        let next = text.index(after: end)
        let nextUnits = units + text[end..<next].utf16.count
        if nextUnits > maxCodeUnits {
            break
        }
        units = nextUnits
        end = next
    }
    return String(text[..<end])
}

private func trimEnd(_ text: String) -> String {
    var end = text.endIndex
    while end > text.startIndex, text[text.index(before: end)].isWhitespace {
        end = text.index(before: end)
    }
    return String(text[..<end])
}

// Minimal stand-in for the web remend repair: appends closing tokens for
// markup that a streamed chunk left unclosed.
private func repairStreamSource(_ source: String) -> String {
    if let fence = unclosedFenceClose(source) {
        return source + fence
    }
    var repaired = source
    if let backtickRun = unclosedBacktickRun(source) {
        repaired += String(repeating: "`", count: backtickRun)
    }
    if let marker = unclosedEmphasisMarker(repaired) {
        repaired += marker
    }
    return repaired
}

private func unclosedFenceClose(_ source: String) -> String? {
    var activeFence: FenceMarker?
    for lineRange in getLines(source) {
        let line = lineRange.line
        if let fence = activeFence {
            if isClosingFence(line, fence) {
                activeFence = nil
            }
            continue
        }
        if let opening = getFenceMarker(line) {
            activeFence = opening
        }
    }
    guard let activeFence else { return nil }
    return "\n" + String(repeating: activeFence.character, count: activeFence.length)
}

private func unclosedBacktickRun(_ source: String) -> Int? {
    var openRun: Int?
    var index = source.startIndex
    while index < source.endIndex {
        guard source[index] == "`" else {
            index = source.index(after: index)
            continue
        }
        var length = 0
        while index < source.endIndex, source[index] == "`" {
            length += 1
            index = source.index(after: index)
        }
        if openRun == length {
            openRun = nil
        } else if openRun == nil {
            openRun = length
        }
    }
    return openRun
}

private func unclosedEmphasisMarker(_ source: String) -> String? {
    var open: (character: Character, count: Int)?
    var index = source.startIndex
    while index < source.endIndex {
        let character = source[index]
        if character == "`" {
            index = skipCodeSpan(from: index, in: source)
        } else if character == "*" || character == "_" {
            let runStart = index
            var count = 0
            while index < source.endIndex, source[index] == character {
                count += 1
                index = source.index(after: index)
            }
            guard count <= 3 else { continue }
            let previous = runStart > source.startIndex ? source[source.index(before: runStart)] : nil
            let next = index < source.endIndex ? source[index] : nil
            let canOpen = canOpenEmphasis(character: character, previous: previous, next: next)
            let canClose = canCloseEmphasis(character: character, previous: previous, next: next)
            if canClose, open?.character == character, open?.count == count {
                open = nil
            } else if canOpen, open == nil {
                open = (character, count)
            }
        } else {
            index = source.index(after: index)
        }
    }
    guard let open else { return nil }
    return String(repeating: open.character, count: open.count)
}

private func canOpenEmphasis(character: Character, previous: Character?, next: Character?) -> Bool {
    guard next == nil || !next!.isWhitespace else { return false }
    if character == "_" {
        return previous == nil || !isWordCharacter(previous!)
    }
    return true
}

private func canCloseEmphasis(character: Character, previous: Character?, next: Character?) -> Bool {
    guard previous == nil || !previous!.isWhitespace else { return false }
    if character == "_" {
        return next == nil || !isWordCharacter(next!)
    }
    return true
}

private func skipCodeSpan(from start: String.Index, in source: String) -> String.Index {
    var index = start
    var length = 0
    while index < source.endIndex, source[index] == "`" {
        length += 1
        index = source.index(after: index)
    }
    while index < source.endIndex {
        if source[index] == "`" {
            var closing = 0
            while index < source.endIndex, source[index] == "`" {
                closing += 1
                index = source.index(after: index)
            }
            if closing == length {
                return index
            }
        } else {
            index = source.index(after: index)
        }
    }
    return source.endIndex
}