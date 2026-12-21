#if DEBUG
import ConversationFeature
import Foundation
import SwiftUI

/// Bare URLs, `www.` hosts and emails that become links (remark-gfm
/// autolink literals), next to written links, code, a table and prose with
/// quotes and dashes that stay as typed. `Debug-Markdown-Rich` has every
/// other construct and no literal, so it must look the same with or
/// without autolinks. `Debug-Markdown-Tildes` has single tildes that stay
/// text, list numbers that skip, and a command that is still running.
@MainActor
enum AutolinkHarness {
    nonisolated static let screenIDs = ["Debug-Markdown-Autolinks", "Debug-Markdown-Rich", "Debug-Markdown-Tildes"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        if id == "Debug-Markdown-Tildes" { return AnyView(HarnessConversation(model: tildesModel(now))) }
        let n = 54
        let chat = AgentsHarness.chat(n, "Find the flaky test", status: "waiting", ago: 4, now: now, extra: [:])
        let prompt = id == "Debug-Markdown-Rich" ? "Summarize the fix" : "Why did https://github.com/coder/coder/pull/9 fail?"
        return AnyView(HarnessConversation(model: ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": prompt]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [["type": "text", "text": id == "Debug-Markdown-Rich" ? rich : autolinks]]),
        ])))
    }

    private static func tildesModel(_ now: Date) -> ConversationModel {
        let n = 55
        let chat = AgentsHarness.chat(n, "Plan the index migration", status: "running", ago: 2, now: now, extra: [:])
        return ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [[
                "type": "text", "text": "Does the migration take ~5 min?\nOr 10~15 with the backfill?",
            ]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "reasoning", "text": "### Estimating ~5 min, ~~not~~ 10~15 min\n\nThe backfill dominates."],
                ["type": "text", "text": tildes],
                ["type": "tool-call", "tool_call_id": "run1", "tool_name": "execute", "args": ["command": "go test ./..."]],
            ]),
        ])
    }

    private static let tildes = """
    Each step takes ~5 min, so 10~15 min total. ~~The old 30 min estimate~~ no longer holds.

    1. Stop the workers
    3. Run the migration
    4. Backfill the index

    Then, in any order:

    1. Check the logs
    1. Check the metrics
    1. Restart the workers

    > 2) Retry the failed batch
    > 5) Page the on-call
    """

    private static let rich = """
    ## Fix summary

    The **heartbeat** test now waits for the *flush*. See the [pull request](https://github.com/coder/coder/pull/9) \
    and ~~the old retry~~ the `Runner` change.

    1. Inject the clock
    2. Wait for the flush

    > Run it 200 times before merging.

    ```go
    func TestHeartbeat(t *testing.T) {
    \tclock.Advance(time.Second)
    }
    ```

    | Step | Result |
    | --- | :---: |
    | Unit | [passed](https://ci.example.com/1) |
    """

    private static let autolinks = """
    ## Flaky test report

    The failing run is https://github.com/coder/coder/actions/runs/123456. See www.coder.com/docs for the \
    retry policy (or the [written guide](https://coder.com/docs/guide)), and mail oncall@coder.com if it \
    fails again.

    The preview is up at http://localhost:3000/agents?tab=chats. Ignore `https://example.com/in-code`.

    | Check | Link |
    | --- | --- |
    | Logs | https://grafana.example.com/d/abc |

    It's "flaky"... retry with --force, not ---.
    """
}
#endif
