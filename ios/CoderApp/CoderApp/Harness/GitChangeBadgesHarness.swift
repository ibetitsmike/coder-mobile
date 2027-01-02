#if DEBUG
import PanelFeature
import SwiftUI

/// Every change badge the Git panel draws (A, M, D, a changed rename and a
/// pure rename), in the compact file list and in the regular width inline
/// diff headers, colored like the web's `changeColor` (`utils/diffColors.ts`).
/// The split variant shows the changed-line colors on both sides.
@MainActor
enum GitChangeBadgesHarness {
    nonisolated static let screenIDs = ["Debug-GitChangeBadges", "Debug-GitChangeBadges-Inline", "Debug-GitChangeBadges-Split"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let panel = PanelHarness.panel(diff: diff)
        // Split diffs need regular width, so this one is for iPad.
        if id.hasSuffix("-Split") { panel.git.setDiffStyle(.split) }
        return AnyView(GitChangeBadgesScreen(panel: panel, isInline: !id.hasSuffix("Badges")))
    }

    static let diff = """
    diff --git a/agent/clock.go b/agent/clock.go
    new file mode 100644
    index 0000000..4f2a9c1
    --- /dev/null
    +++ b/agent/clock.go
    @@ -0,0 +1 @@
    +package agent
    diff --git a/agent/heartbeat.go b/agent/heartbeat.go
    index 3b18e51..a9c2f04 100644
    --- a/agent/heartbeat.go
    +++ b/agent/heartbeat.go
    @@ -1 +1 @@
    -interval := 5 * time.Second
    +interval := cfg.HeartbeatInterval
    diff --git a/agent/sleep.go b/agent/sleep.go
    deleted file mode 100644
    index 7d1e0b3..0000000
    --- a/agent/sleep.go
    +++ /dev/null
    @@ -1 +0,0 @@
    -package agent
    diff --git a/agent/reaper.go b/agent/reaper/reaper.go
    similarity index 92%
    rename from agent/reaper.go
    rename to agent/reaper/reaper.go
    index 1c0de55..2b7f3aa 100644
    --- a/agent/reaper.go
    +++ b/agent/reaper/reaper.go
    @@ -1 +1 @@
    -package agent
    +package reaper
    diff --git a/agent/doc.go b/agent/agentdoc/doc.go
    similarity index 100%
    rename from agent/doc.go
    rename to agent/agentdoc/doc.go

    """
}

struct GitChangeBadgesScreen: View {
    let panel: ChatPanelModel
    let isInline: Bool

    var body: some View {
        Group {
            if isInline {
                NavigationStack {
                    ChatPanelView(model: panel, isInline: true) {}
                        .toolbar(.hidden, for: .navigationBar)
                }
            } else {
                ChatPanelView(model: panel, isInline: false) {}
            }
        }
        .task {
            await PanelHarness.selectWorking(panel)
            if isInline { panel.git.openFile = panel.git.currentFiles.first?.name }
        }
    }
}
#endif
