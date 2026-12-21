#if DEBUG
import PanelFeature
import SwiftUI

/// The Git view switcher with one pull request in each state (merged,
/// closed, draft, open), so the menu rows and the selected trigger show
/// every state glyph and color, and long titles truncate next to them.
/// Open the menu with `-CoderOpenSelect open`.
@MainActor
enum GitPRStatesHarness {
    nonisolated static let screenIDs = ["Debug-GitPRStates"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(GitPRStatesScreen(panel: PanelHarness.panel(pullRequests: pullRequests)))
    }

    static let pullRequests: [[String: Any]] = [
        pullRequest(32191, "merged", "fix(provisionerd): wait for the heartbeat flush before closing the job stream", branch: PanelHarness.branch),
        pullRequest(32044, "closed", "chore: drop the legacy heartbeat interval flag", branch: "chore/drop-heartbeat-flag"),
        pullRequest(32207, "open", "feat(agent): inject a clock into the runner so tests control time", branch: "feat/runner-clock", draft: true),
        pullRequest(32215, "open", "test(provisionerd): cover the timeout path", branch: "test/provisioner-timeout"),
    ]

    private static func pullRequest(_ number: Int, _ state: String, _ title: String, branch: String, draft: Bool = false) -> [String: Any] {
        [
            "chat_id": ConversationHarness.chatID, "remote_origin": PanelHarness.origin, "git_branch": branch,
            "url": "https://github.com/coder/coder/pull/\(number)", "pull_request_state": state,
            "pull_request_title": title, "pull_request_draft": draft,
            "changes_requested": false, "additions": 42, "deletions": 7, "changed_files": 5,
            "base_branch": "main", "head_branch": branch, "pr_number": number, "commits": 3,
        ]
    }
}

struct GitPRStatesScreen: View {
    let panel: ChatPanelModel

    var body: some View {
        ChatPanelView(model: panel, isInline: false) {}
    }
}
#endif
