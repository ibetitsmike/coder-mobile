import DiffKit
import Foundation

/// The selection of an open inline comment input (`CommentBoxState`,
/// `AP/utils/diffCommentSelection.ts:30-36`). `start` and `end` are each on
/// their own side; a cross-side pair must not be compared.
public struct DiffCommentBox: Hashable, Sendable {
    public var fileName: String
    public var start: Int
    public var startSide: DiffSide
    public var end: Int
    public var endSide: DiffSide

    public init(fileName: String, line: Int, side: DiffSide) {
        self.fileName = fileName
        start = line
        startSide = side
        end = line
        endSide = side
    }

    /// Extends the selection to a second line, as a drag across line
    /// numbers does on the web.
    public func extended(to line: Int, side: DiffSide) -> DiffCommentBox {
        var next = self
        next.end = line
        next.endSide = side
        return next
    }

    /// `contentRangeForBox` (`diffCommentSelection.ts:109-129`): a same-side
    /// selection is normalized to min..max; a cross-side one uses its end
    /// point, because the two numbers belong to different file versions.
    public var contentRange: (startLine: Int, endLine: Int, side: DiffSide) {
        if startSide == endSide {
            return (min(start, end), max(start, end), startSide)
        }
        return (end, end, endSide)
    }

    /// Whether a rendered line falls inside the highlighted selection.
    public func contains(line: Int, side: DiffSide) -> Bool {
        let range = contentRange
        if startSide != endSide {
            return (line == start && side == startSide) || (line == end && side == endSide)
        }
        return side == range.side && line >= range.startLine && line <= range.endLine
    }
}

/// What "Add to Message" puts in the composer (docs/07 section 7.4): a
/// `file-reference` part and the comment text after it.
public struct DiffLineComment: Hashable, Sendable {
    public var fileName: String
    public var startLine: Int
    public var endLine: Int
    public var content: String
    public var text: String

    public init(fileName: String, startLine: Int, endLine: Int, content: String, text: String) {
        self.fileName = fileName
        self.startLine = startLine
        self.endLine = endLine
        self.content = content
        self.text = text
    }

    /// `handleSubmitComment` (`CommentableDiffViewer.tsx:294-316`) with the
    /// input's trimmed text. Nil for blank text, which the input cannot submit.
    public init?(box: DiffCommentBox, files: [GitFileDiff], text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let range = box.contentRange
        let content = files.first { $0.name == box.fileName }?
            .content(startLine: range.startLine, endLine: range.endLine, side: range.side) ?? ""
        self.init(fileName: box.fileName, startLine: range.startLine, endLine: range.endLine, content: content, text: text)
    }
}

/// The chat composer as the panel uses it. The app connects it to the
/// conversation's composer, since feature packages do not import each other.
@MainActor
public protocol PanelComposer: AnyObject {
    /// The composer's plain text.
    var panelDraftText: String { get }
    /// The number of pending line comments in the draft.
    var pendingLineCommentCount: Int { get }
    /// Appends text to the draft.
    func panelInsertText(_ text: String)
    func addLineComment(_ comment: DiffLineComment)
    func focusComposer()
}
