import CoderModels
import DesignKit
import SwiftUI
#if DEBUG
import CoderModels
#endif

/// How a diff lays out its lines (`agents.diff-view-style`).
public enum DiffLayout: Hashable, Sendable {
    case unified
    case split
}

/// A line's address for selection: its number on one side.
public struct DiffLineRef: Hashable, Sendable {
    public var side: DiffSide
    public var number: Int

    public init(side: DiffSide, number: Int) {
        self.side = side
        self.number = number
    }
}

extension DiffLine {
    /// The side a tap selects: deletions for a removed line, additions for
    /// the rest, as the web's selection defaults to additions.
    public var ref: DiffLineRef? {
        switch kind {
        case .deletion: oldNumber.map { DiffLineRef(side: .deletions, number: $0) }
        case .addition, .context: newNumber.map { DiffLineRef(side: .additions, number: $0) }
        }
    }
}

/// One rendered row of a file diff.
public enum DiffRow: Hashable, Sendable, Identifiable {
    case hunkHeader(index: Int, text: String)
    case hiddenLines(index: Int, HiddenLines)
    case unified(index: Int, line: DiffLine)
    /// A split row: the pre-image line on the left, the post-image on the right.
    case split(index: Int, left: DiffLine?, right: DiffLine?)

    public var id: Int {
        switch self {
        case .hunkHeader(let index, _), .hiddenLines(let index, _): index
        case .unified(let index, _), .split(let index, _, _): index
        }
    }

    /// The line refs this row shows.
    public var refs: [DiffLineRef] {
        switch self {
        case .hunkHeader, .hiddenLines: []
        case .unified(_, let line): line.ref.map { [$0] } ?? []
        case .split(_, let left, let right):
            [
                left.flatMap { line in line.oldNumber.map { DiffLineRef(side: .deletions, number: $0) } },
                right.flatMap { line in line.newNumber.map { DiffLineRef(side: .additions, number: $0) } },
            ].compactMap { $0 }
        }
    }
}

extension DiffHunk {
    /// `@@ -a,b +c,d @@` and the function context after it.
    public var infoText: String {
        let range = "@@ -\(oldStart),\(oldLines) +\(newStart),\(newLines) @@"
        return context.isEmpty ? range : "\(range) \(context)"
    }
}

extension GitFileDiff {
    /// The file's rows, in the web's order (`DiffHunk.blocks`). Split pairs a
    /// change block's i-th deletion with its i-th addition; context lines
    /// show on both sides.
    public func rows(layout: DiffLayout) -> [DiffRow] {
        rows(layout: layout, hidden: nil)
    }

    fileprivate func rows(layout: DiffLayout, hidden: [HiddenLines?]?) -> [DiffRow] {
        var rows: [DiffRow] = []
        for (hunkIndex, hunk) in hunks.enumerated() {
            if let hidden {
                if let hidden = hidden[hunkIndex] {
                    rows.append(.hiddenLines(index: rows.count, hidden))
                }
            } else {
                rows.append(.hunkHeader(index: rows.count, text: hunk.infoText))
            }
            switch layout {
            case .unified:
                for line in hunk.unifiedLines {
                    rows.append(.unified(index: rows.count, line: line))
                }
            case .split:
                for block in hunk.blocks {
                    switch block {
                    case .context(let lines):
                        for line in lines {
                            rows.append(.split(index: rows.count, left: line, right: line))
                        }
                    case .change(let deletions, let additions):
                        for offset in 0..<max(deletions.count, additions.count) {
                            rows.append(.split(
                                index: rows.count,
                                left: offset < deletions.count ? deletions[offset] : nil,
                                right: offset < additions.count ? additions[offset] : nil
                            ))
                        }
                    }
                }
            }
        }
        if let hidden, let last = hidden[hunks.count] {
            rows.append(.hiddenLines(index: rows.count, last))
        }
        return rows
    }
}

extension ExpandedDiff {
    public func rows(layout: DiffLayout) -> [DiffRow] {
        file.rows(layout: layout, hidden: hidden)
    }
}

// MARK: - Views

/// The hunk header band (docs/10 screen 13).
public struct DiffHunkHeaderView: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(verbatim: text)
            .coderTextStyle(.code)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CoderColor.contentLink.opacity(0.12))
    }
}

/// One side of a diff line: number, sign and content. Added and removed
/// lines are tinted; a selected line gets an accent leading rule. Without a
/// line it is the missing side of a split row (`DiffBufferView`).
public struct DiffLineView: View {
    let line: DiffLine?
    let number: Int?
    let numberDigits: Int
    let isSelected: Bool
    let wraps: Bool
    let emphasis: [Range<Int>]
    let fillsHeight: Bool

    /// `numberDigits` sizes the number column for the whole file (see
    /// `[DiffHunk].lineNumberDigits`), so every row's sign lines up.
    /// `emphasis` holds the changed words as UTF-16 ranges of the line's
    /// text (`DiffEmphasis`). `fillsHeight` stretches the line, background
    /// and all, to the height its container proposes, with the text at the
    /// top: a split row's two sides share one height, as the cells of the
    /// web's split grid do.
    public init(line: DiffLine?, number: Int?, numberDigits: Int, isSelected: Bool, wraps: Bool, emphasis: [Range<Int>] = [], fillsHeight: Bool = false) {
        self.line = line
        self.number = number
        self.numberDigits = numberDigits
        self.isSelected = isSelected
        self.wraps = wraps
        self.emphasis = emphasis
        self.fillsHeight = fillsHeight
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.DiffLine")
#endif
        if line == nil {
            DiffBufferView(numberText: numberText)
        } else {
            lineBody
        }
    }

    /// Everything in an unwrapped row but its text: the paddings, the
    /// number column and the sign column of `lineBody`.
    nonisolated static func unwrappedChromeWidth(numberWidth: CGFloat) -> CGFloat {
        4 + Swift.max(26, numberWidth) + 8 + 16 + 8
    }

    private var lineBody: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Right-aligned in a 34pt box with 8pt after the number, as the
            // design draws it (`.k-dl .n`). Padding to the file's widest number
            // (spaces and digits share one advance in the monospaced font) sizes
            // the column to the file, as the web sizes its gutter.
            Text(verbatim: numberText)
                .foregroundStyle(numberColor)
                .frame(minWidth: 26, alignment: .trailing)
                .padding(.trailing, 8)
            Text(verbatim: sign)
                .foregroundStyle(signColor)
                .frame(width: 16, alignment: .leading)
            contentText
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(wraps ? nil : 1)
                .fixedSize(horizontal: !wraps, vertical: true)
            Spacer(minLength: 0)
        }
        .coderTextStyle(.code)
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
        .frame(minHeight: 22)
        // A min-only frame takes a shorter proposed height and lets wrapped
        // text spill over its neighbors; the transcript's self-sizing cells
        // can propose one when a line wraps at the width boundary.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        .background(background)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle().fill(CoderColor.contentLink).frame(width: 3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// docs/09: "added", "removed" or "unchanged", then the line number,
    /// then the content.
    private var accessibilityText: String {
        guard let line, let number else { return content }
        let change = switch line.kind {
        case .addition: L10n.string("diff.line.added")
        case .deletion: L10n.string("diff.line.removed")
        case .context: L10n.string("diff.line.unchanged")
        }
        return L10n.format("diff.line.label", change, number, HiddenCharacters.shown(line.text))
    }

    private var numberText: String {
        let text = number.map(String.init) ?? ""
        return String(repeating: " ", count: max(0, numberDigits - text.count)) + text
    }

    private var content: String {
        guard let line else { return "" }
        return line.text.isEmpty ? " " : expandingTabs(HiddenCharacters.shown(line.text))
    }

    @ViewBuilder
    private var contentText: some View {
        if let line, let segments = emphasisSegments(HiddenCharacters.shown(line.text), emphasis) {
            segments.reduce(Text(verbatim: "")) { text, segment in
                let piece = Text(verbatim: segment.text)
                guard let span = segment.span else { return Text("\(text)\(piece)") }
                return Text("\(text)\(piece.customAttribute(EmphasisSpan(index: span)))")
            }
            .textRenderer(EmphasisRenderer(color: line.kind == .addition ? CoderColor.surfaceGitAddedEmphasis : CoderColor.surfaceGitDeletedEmphasis))
        } else {
            Text(verbatim: content)
        }
    }

    private var sign: String {
        switch line?.kind {
        case .addition: "+"
        case .deletion: "\u{2212}"
        case .context, nil: ""
        }
    }

    /// `@pierre/diffs` paints changed-line numbers and indicators with the
    /// addition and deletion colors, which the web sets to `git-added` and
    /// `git-deleted` (`SyntaxHighlighter/diffsGitColors.ts`).
    private var signColor: Color {
        line?.kind == .addition ? CoderColor.gitAdded : CoderColor.gitDeleted
    }

    private var numberColor: Color {
        switch line?.kind {
        case .addition: CoderColor.gitAdded
        case .deletion: CoderColor.gitDeleted
        case .context, nil: CoderColor.contentSecondary
        }
    }

    private var background: Color {
        switch line?.kind {
        case .addition: CoderColor.surfaceGitAdded
        case .deletion: CoderColor.surfaceGitDeleted
        case .context, nil: .clear
        }
    }
}

/// The missing side of a split row: `@pierre/diffs` draws a gutter buffer
/// (`[data-gutter-buffer=buffer]`, `--diffs-bg-context-gutter`) beside a
/// content buffer of diagonal stripes (`[data-content-buffer]`). It fills the
/// row's height and is hidden from VoiceOver.
struct DiffBufferView: View {
    let numberText: String

    var body: some View {
        HStack(spacing: 0) {
            // The number and sign columns at their widths in the line rows.
            Text(verbatim: numberText)
                .frame(minWidth: 26, alignment: .trailing)
                .padding(.leading, 4)
                .padding(.trailing, 8 + 16)
                .frame(maxHeight: .infinity)
                .background(CoderColor.diffsBgContextGutter)
            DiffBufferStripes()
        }
        .coderTextStyle(.code)
        .frame(minHeight: 22)
        .accessibilityHidden(true)
    }
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    /// The space a file's rows are laid out in, which anchors the buffer
    /// stripes so a run of missing rows reads as one striped area.
    public static var diffRows: NamedCoordinateSpace { .named("DiffKit.diffRows") }
}

/// `[data-content-buffer]`: `repeating-linear-gradient(-45deg, transparent,
/// transparent calc(3px * 1.414), var(--diffs-bg-buffer) calc(3px * 1.414),
/// var(--diffs-bg-buffer) calc(4px * 1.414))` on an 8px tile at
/// `background-position: 5px 0`, over `--diffs-bg`. That is a stripe along
/// each line x + y = 6 (mod 8), 1.414px across. One stroked path per cell.
struct DiffBufferStripes: View {
    @State private var top: CGFloat = 0

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.Stripes")
#endif
        Canvas { context, size in
            #if DEBUG
            StreamPerfSpans.count("draw.Stripes")
            #endif
            let first = (6 - top).truncatingRemainder(dividingBy: 8) - 8
            var path = Path()
            var offset = first
            while offset <= size.width + size.height + 8 {
                path.move(to: CGPoint(x: offset, y: 0))
                path.addLine(to: CGPoint(x: offset - size.height, y: size.height))
                offset += 8
            }
            context.stroke(path, with: .color(CoderColor.diffsBgBuffer), lineWidth: 2.squareRoot())
        }
        .background(CoderColor.surfacePrimary)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .diffRows).minY } action: { top = $0 }
    }
}

extension [DiffHunk] {
    /// The digit count of the file's last line number, which sets the web's
    /// number column width: `totalLines` from the last hunk's end on either
    /// side (`@pierre/diffs` `DiffHunksRenderer.js`,
    /// `getTotalLineCountFromHunks`, `createPreElement.js`).
    public var lineNumberDigits: Int {
        guard let last else { return 1 }
        func end(_ start: Int, _ count: Int) -> Int { start - (count == 0 ? 0 : 1) + count }
        return String(Swift.max(end(last.newStart, last.newLines), end(last.oldStart, last.oldLines))).count
    }
}

#if canImport(UIKit)
extension [DiffHunk] {
    /// The width of an unwrapped unified row that fits the file's widest
    /// line in `font`, the `.code` style, so the file can scroll sideways as
    /// one block. An ASCII line is its columns times the monospaced advance;
    /// any other line is measured, as wide and emoji glyphs fall back to
    /// fonts with their own advances.
    public func unwrappedRowWidth(font: UIFont) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let advance = ("0" as NSString).size(withAttributes: attributes).width
        var columns = 1
        var measured: CGFloat = 0
        for hunk in self {
            for line in hunk.lines {
                if let ascii = asciiColumns(line.text) {
                    columns = Swift.max(columns, ascii)
                } else {
                    measured = Swift.max(measured, (expandingTabs(HiddenCharacters.shown(line.text)) as NSString).size(withAttributes: attributes).width)
                }
            }
        }
        let text = Swift.max(CGFloat(columns) * advance, measured).rounded(.up)
        return DiffLineView.unwrappedChromeWidth(numberWidth: CGFloat(lineNumberDigits) * advance) + text
    }
}

/// The columns of an ASCII line after `expandingTabs`, nil for any other.
private func asciiColumns(_ text: String) -> Int? {
    var column = 0
    for byte in text.utf8 {
        guard byte < 0x80 else { return nil }
        column += byte == UInt8(ascii: "\t") ? 2 - column % 2 : 1
    }
    return column
}
#endif

/// Tabs advance to the next multiple of 2 columns, the web's diff
/// `tab-size` (`@pierre/diffs` `style.js`, `--diffs-tab-size` unset by the
/// site). SwiftUI's own tab stops are a fixed 28pt, so their width in
/// columns changes with Dynamic Type.
func expandingTabs(_ text: String, tabSize: Int = 2) -> String {
    var column = 0
    return expandingTabs(text, tabSize: tabSize, column: &column)
}

/// `expandingTabs` for a piece of a line that starts at `column`, which it
/// advances past the piece.
func expandingTabs(_ text: String, tabSize: Int = 2, column: inout Int) -> String {
    guard text.contains("\t") else {
        column += text.count
        return text
    }
    var result = ""
    for character in text {
        if character == "\t" {
            let spaces = tabSize - column % tabSize
            result += String(repeating: " ", count: spaces)
            column += spaces
        } else {
            result.append(character)
            column += 1
        }
    }
    return result
}

/// A line's display text cut at its emphasized ranges, tabs expanded across
/// the cuts; each emphasized piece carries its span's index. nil without
/// emphasis or when a range does not fit the text.
func emphasisSegments(_ text: String, _ emphasis: [Range<Int>]) -> [(text: String, span: Int?)]? {
    guard !emphasis.isEmpty else { return nil }
    let utf16 = text.utf16
    var segments: [(text: String, span: Int?)] = []
    var column = 0
    var position = 0
    func append(_ range: Range<Int>, span: Int?) {
        guard !range.isEmpty else { return }
        let start = String.Index(utf16Offset: range.lowerBound, in: text)
        let end = String.Index(utf16Offset: range.upperBound, in: text)
        segments.append((expandingTabs(String(text[start..<end]), column: &column), span))
    }
    for (index, range) in emphasis.enumerated() {
        guard range.lowerBound >= position, range.upperBound <= utf16.count else { return nil }
        append(position..<range.lowerBound, span: nil)
        append(range, span: index)
        position = range.upperBound
    }
    append(position..<utf16.count, span: nil)
    return segments
}

/// One emphasized span of a diff line. Spans differ by index, so two that
/// touch still draw as two boxes, as the web's adjacent `data-diff-span`
/// elements do.
struct EmphasisSpan: TextAttribute {
    var index: Int
}

/// Draws a rounded box behind each emphasized span, one per line fragment
/// the span covers (`[data-diff-span]`: `border-radius: 3px` and
/// `box-decoration-break: clone`, `@pierre/diffs` `style.js`). It only
/// draws, so the text lays out and wraps as it does without emphasis.
struct EmphasisRenderer: TextRenderer {
    var color: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            // A span can come out as several runs, for example where a font
            // fallback covers part of it.
            var boxes: [(index: Int, rect: CGRect)] = []
            for run in line {
                guard let span = run[EmphasisSpan.self] else { continue }
                let rect = run.typographicBounds.rect
                if let last = boxes.last, last.index == span.index {
                    boxes[boxes.count - 1].rect = last.rect.union(rect)
                } else {
                    boxes.append((span.index, rect))
                }
            }
            for box in boxes {
                context.fill(RoundedRectangle(cornerRadius: 3).path(in: box.rect), with: .color(color))
            }
        }
        for line in layout {
            context.draw(line)
        }
    }
}
