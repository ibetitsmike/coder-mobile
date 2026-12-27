import DiffKit
import Testing
@testable import PanelFeature

/// The comment editor opens under the row that shows the selection's end,
/// also where the web's row order moves lines (`DiffHunk.blocks`).
struct DiffCommentAnchorTests {
    /// An interleaved group, a group the realign splits, a pure addition and
    /// a pure deletion (the `Debug-RowOrder` harness diff).
    static let diff = """
    diff --git a/n.go b/n.go
    --- a/n.go
    +++ b/n.go
    @@ -20,11 +20,15 @@
     \tn.mu.Lock()
     \tdefer n.mu.Unlock()
    -\tif msg.ID == "" {
    +\tif msg.ID == uuid.Nil {
    -\t\treturn errEmpty
    +\t\treturn xerrors.New("empty message")
     \t}
    -\treturn n.send(ctx, msg)
    +\tn.log.Debug(ctx, "sending")
    +\tdefer n.metrics.Observe()
    +\treturn n.send(ctx, msg, n.timeout)
     }
     
    +// Close stops the notifier.
    +func (n *Notifier) Close() error { return nil }
    +
     // Notify sends without a context.
    -// Deprecated: use Send.
     func (n *Notifier) Notify(msg Message) {
    """

    static let ends = [
        DiffLineRef(side: .deletions, number: 22), DiffLineRef(side: .additions, number: 22),
        DiffLineRef(side: .deletions, number: 25), DiffLineRef(side: .additions, number: 25),
        DiffLineRef(side: .additions, number: 27), DiffLineRef(side: .additions, number: 32),
        DiffLineRef(side: .deletions, number: 29), DiffLineRef(side: .additions, number: 34),
    ]

    @Test(arguments: [DiffLayout.unified, .split], ends)
    func editorFollowsTheRowShowingTheEnd(_ layout: DiffLayout, _ end: DiffLineRef) throws {
        let file = try #require(parseGitDiff(Self.diff).first)
        let segments = FileDiffContent.segments(file.rows(layout: layout), editorAfter: end)
        let editor = try #require(segments.firstIndex(of: .editor))
        #expect(segments.filter { $0 == .editor }.count == 1)
        guard editor > 0, case .lines(_, let rows) = segments[editor - 1], let last = rows.last else {
            Issue.record("no lines before the editor")
            return
        }
        #expect(last.refs.contains(end))
        let shown = segments.flatMap { segment -> [DiffRow] in
            if case .lines(_, let rows) = segment { rows } else { [] }
        }
        #expect(shown == file.rows(layout: layout).filter { if case .hunkHeader = $0 { false } else { true } })
    }

    @Test func splitEditorOpensUnderTheRealignedPair() throws {
        let file = try #require(parseGitDiff(Self.diff).first)
        let segments = FileDiffContent.segments(file.rows(layout: .split), editorAfter: DiffLineRef(side: .deletions, number: 25))
        let editor = try #require(segments.firstIndex(of: .editor))
        guard case .lines(_, let rows) = segments[editor - 1], case .split(_, let left, let right) = rows.last else {
            Issue.record("no split row before the editor")
            return
        }
        #expect(left?.oldNumber == 25)
        #expect(right?.newNumber == 27)
    }

    @Test(arguments: [DiffLayout.unified, .split])
    func hiddenRowsFormSegments(_ layout: DiffLayout) throws {
        let file = try #require(parseGitDiff(Self.diff).first)
        let expanded = try #require(file.expanded(with: nil, opened: [:]))
        let segments = FileDiffContent.segments(expanded.rows(layout: layout), editorAfter: nil)
        guard segments.count == 3,
              case .hidden = segments[0],
              case .lines = segments[1],
              case .hidden = segments[2] else {
            Issue.record("expected hidden, lines, hidden segments")
            return
        }
    }
}
