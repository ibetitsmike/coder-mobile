#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import PanelFeature
import QueryCache
import SwiftUI

/// Changed lines with word emphasis: a renamed call with a new argument, a
/// whitespace-only change, an interleaved group and a long line whose
/// emphasized span wraps. As an `edit_files` tool card (`-Tool`), and in the
/// Git panel unified (`-Unified`) and split (`-Split`, for iPad).
/// `-Emoji` deletes the last person of a ZWJ family emoji, so the deleted
/// line's emphasized span starts inside the grapheme cluster.
@MainActor
enum WordEmphasisHarness {
    nonisolated static let screenIDs = ["Debug-WordEmphasis-Tool", "Debug-WordEmphasis-Unified", "Debug-WordEmphasis-Split", "Debug-WordEmphasis-Emoji"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        if id.hasSuffix("-Tool") {
            return editFilesCard(
                n: 61, title: "Retry the heartbeat", prompt: "Send the job ID with each heartbeat.", path: "provisionerd/heartbeat.go",
                search: "r.send(ctx, \"heartbeat\")", replace: "r.sendHeartbeat(ctx, \"heartbeat\", r.jobID)", diff: hunks
            )
        }
        if id.hasSuffix("-Emoji") {
            let panel = PanelHarness.panel(diff: "diff --git a/README.md b/README.md\nindex 1c2d3e4..5f6a7b8 100644\n" + emojiHunks)
            return AnyView(GitChangeBadgesScreen(panel: panel, isInline: true))
        }
        let panel = PanelHarness.panel(diff: "diff --git a/provisionerd/heartbeat.go b/provisionerd/heartbeat.go\nindex 3b18e51..a9c2f04 100644\n" + hunks)
        if id.hasSuffix("-Split") { panel.git.setDiffStyle(.split) }
        return AnyView(GitChangeBadgesScreen(panel: panel, isInline: true))
    }

    /// An `edit_files` tool card that shows `diff`, expanded.
    static func editFilesCard(n: Int, title: String, prompt: String, path: String, search: String, replace: String, diff: String) -> AnyView {
        let now = Date()
        let chat = AgentsHarness.chat(n, title, status: "waiting", ago: 2, now: now, extra: [:])
        let assistant: [[String: Any]] = [
            [
                "type": "tool-call", "tool_call_id": "edit", "tool_name": "edit_files",
                "args": ["files": [["path": path, "edits": [["search": search, "replace": replace]]]]],
            ],
            [
                "type": "tool-result", "tool_call_id": "edit", "tool_name": "edit_files",
                "result": ["files": [["path": path, "diff": diff]]],
            ],
        ]
        let history = [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": prompt]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, assistant),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        let cache = QueryCache()
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in
            UserPreferenceSettings(
                thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .alwaysExpanded,
                collapseAssistantSteps: false, agentChatSendShortcut: .enter
            )
        }
        return AnyView(HarnessConversation(model: ConversationModel(chatID: chat.id, service: service, cache: cache, registry: ChatStoreRegistry())))
    }

    private static let hunks = """
    --- a/provisionerd/heartbeat.go
    +++ b/provisionerd/heartbeat.go
    @@ -12,9 +12,9 @@ func (r *Runner) heartbeat(ctx context.Context) error {
     \tticker := r.clock.NewTicker(r.interval)
     \tdefer ticker.Stop()
    -\tfor {
    +\tfor  {
    -\terr := r.send(ctx, "heartbeat")
    +\terr := r.sendHeartbeat(ctx, "heartbeat", r.jobID)
    -\tif err != nil {
    -\t\treturn xerrors.Errorf("send heartbeat: %w", err)
    +\tif err != nil && !errors.Is(err, context.Canceled) {
    +\t\treturn xerrors.Errorf("send heartbeat for job %s after %d attempts: %w", r.jobID, r.attempts, err)
     \t}
     \treturn nil
     }

    """

    private static let emojiHunks = """
    --- a/README.md
    +++ b/README.md
    @@ -30 +30 @@
    -family \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} done
    +family \u{1F468}\u{200D}\u{1F469} done

    """
}
#endif
