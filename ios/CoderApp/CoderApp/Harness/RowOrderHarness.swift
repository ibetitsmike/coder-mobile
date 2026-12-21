#if DEBUG
import PanelFeature
import SwiftUI

/// Change groups laid out as the web lays them out: an interleaved group
/// (deletions first), a group the similarity realign splits (the deletion
/// beside the last of three additions), a pure addition and a pure deletion.
/// As an `edit_files` tool card (`-Tool`), and in the Git panel unified
/// (`-Unified`) and split (`-Split`, for iPad).
@MainActor
enum RowOrderHarness {
    nonisolated static let screenIDs = ["Debug-RowOrder-Tool", "Debug-RowOrder-Unified", "Debug-RowOrder-Split"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        if id.hasSuffix("-Tool") {
            return WordEmphasisHarness.editFilesCard(
                n: 63, title: "Tidy the notifier", prompt: "Use uuid.Nil for empty IDs and add Close.", path: "coderd/notify.go",
                search: "return n.send(ctx, msg)", replace: "return n.send(ctx, msg, n.timeout)", diff: hunks
            )
        }
        let panel = PanelHarness.panel(diff: "diff --git a/coderd/notify.go b/coderd/notify.go\nindex 4d2a7c1..e81b9f3 100644\n" + hunks)
        if id.hasSuffix("-Split") { panel.git.setDiffStyle(.split) }
        return AnyView(GitChangeBadgesScreen(panel: panel, isInline: true))
    }

    private static let hunks = """
    --- a/coderd/notify.go
    +++ b/coderd/notify.go
    @@ -20,11 +20,15 @@ func (n *Notifier) Send(ctx context.Context, msg Message) error {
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
}
#endif
