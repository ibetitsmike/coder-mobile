#if DEBUG
import CoderModels
import ConversationFeature
import SwiftUI

/// The "/" menu where the room above the composer is short: a long
/// message, few or many rows, a query typed while it is open, arrow keys,
/// and a menu that opens late, in both composers.
@MainActor
enum SlashMenuHarness {
    nonisolated static let screenIDs = [
        "Debug-Composer-SlashMenuLong", "Debug-Composer-SlashMenuFew", "Debug-Composer-SlashMenuFilter",
        "Debug-Composer-SlashMenuKeys", "Debug-Composer-SlashMenuLate", "Debug-NewChat-SlashMenuLong",
    ]

    static let message = "Check the flaky provisioner test\nthen rerun the whole suite\nand compare the timings\nwith yesterday's run\n"

    /// Twelve personal skills with descriptions long enough to wrap.
    static func skills() -> [SkillMetadata] {
        let now = AgentsHarness.stamp(Date())
        let rows = [
            ("deslop", "Remove AI-generated code slop from the current branch. Use after writing code to clean up unnecessary comments, defensive checks, and inconsistent style."),
            ("grill-me", "Interview the user relentlessly about a plan or design until reaching shared understanding, resolving each branch of the decision tree."),
            ("reviewer", "Review changed files for bugs, style issues and missing tests, then summarize what to fix before merging."),
            ("triage", "Reproduce a new issue, find the smallest failing case, and label it with the owning team and a severity."),
            ("release-notes", "Draft release notes from merged pull requests, grouped by area, with breaking changes called out first."),
            ("migrate-db", "Write and check a database migration for this service, including the down migration and a backfill plan."),
            ("bisect", "Find the commit that introduced a regression with git bisect and a scripted reproduction."),
            ("perf-trace", "Profile a slow request end to end and report the three biggest costs with file and line references."),
            ("docs-sync", "Update the user docs for every behavior change on this branch and link each page in the summary."),
            ("flake-hunt", "Run a flaky test in a loop under load, capture failing seeds, and explain the race it exposes."),
            ("dep-bump", "Upgrade one dependency, read its changelog for breaking changes, and fix what the build reports."),
            ("handoff", "Write a handoff note: what changed, what was validated, what is left, and who should review it."),
        ]
        return rows.enumerated().map { index, row in
            AgentsHarness.decode(SkillMetadata.self, [
                "id": "skill-long-\(index)", "name": row.0, "description": row.1, "enabled": true,
                "action": false, "display_name": "", "model_invocable": true, "created_at": now, "updated_at": now,
            ])
        }
    }

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-NewChat-SlashMenuLong":
            let model = NewChatHarness.model(prompt: message + "/", personalSkills: skills())
            Task { model.requestFocus() }
            return AnyView(HarnessNewChat(model: model))
        case "Debug-Composer-SlashMenuLong", "Debug-Composer-SlashMenuFew", "Debug-Composer-SlashMenuFilter",
             "Debug-Composer-SlashMenuKeys", "Debug-Composer-SlashMenuLate":
            return AnyView(HarnessConversation(composer: { conversation in
                let text = switch id {
                case "Debug-Composer-SlashMenuFew": message + "/comp"
                case "Debug-Composer-SlashMenuLate": message
                default: message + "/"
                }
                let composer = ConversationHarness.slashComposer(for: conversation, text: text, personalSkills: skills())
                Task {
                    composer.requestFocus()
                    await script(id, composer)
                }
                return composer
            }))
        default:
            return nil
        }
    }

    /// What happens after the screen opens.
    private static func script(_ id: String, _ composer: ComposerModel) async {
        switch id {
        case "Debug-Composer-SlashMenuFilter":
            // Narrows the open menu one letter at a time.
            for letter in "rev" {
                try? await Task.sleep(for: .seconds(1.5))
                type(String(letter), into: composer)
            }
        case "Debug-Composer-SlashMenuKeys":
            // The hardware keyboard's Down arrow, past the menu's fold.
            try? await Task.sleep(for: .seconds(1.5))
            for _ in 0..<9 {
                _ = composer.handleKey(.downArrow, modifiers: [], insertNewline: {})
                try? await Task.sleep(for: .seconds(0.3))
            }
        case "Debug-Composer-SlashMenuLate":
            // Time to scroll the transcript before the menu opens.
            try? await Task.sleep(for: .seconds(5))
            type("/", into: composer)
        default:
            break
        }
    }

    private static func type(_ text: String, into composer: ComposerModel) {
        composer.text += text
        composer.requestCaret(at: composer.text.count)
    }
}
#endif
