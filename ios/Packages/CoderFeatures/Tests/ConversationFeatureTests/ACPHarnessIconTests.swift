import Testing
@testable import ConversationFeature

@Suite("ACP harness icons")
struct ACPHarnessIconTests {
    // `acpHarnessIcon.test.ts`.
    @Test("Recognizes each client in either field", arguments: [
        ("custom-CLAUDE-code", "claude"),
        ("openai-codex-acp", "openai-codex"),
        ("Gemini CLI", "gemini"),
        ("GitHub Copilot (CLI)", "github-copilot"),
        ("Open Code", "opencode"),
        ("goose-acp", "goose"),
        ("Sourcegraph Amp", "amp"),
        ("aider-acp", "aider"),
        ("Cursor Agent", "cursor"),
        ("kiro-cli", "kiro"),
        ("auggie-acp", "auggie"),
        ("Charm Crush", "charm-crush"),
        ("JetBrains Junie", "junie"),
        ("Kilo Code", "kilo-code"),
        ("Roo Code", "roo-code"),
        ("Amazon Q", "amazon-q"),
        ("Devin", "devin"),
        ("pi-acp", "pi"),
        ("Windsurf", "windsurf"),
        ("Zed", "zed"),
    ])
    func recognizes(client: String, icon: String) {
        #expect(acpHarnessIcon(harnessID: client, displayName: "Workspace Assistant") == "harness-\(icon)")
        #expect(acpHarnessIcon(harnessID: "custom-agent", displayName: client) == "harness-\(icon)")
    }

    @Test("Prefers the harness ID over the display name")
    func prefersHarnessID() {
        #expect(acpHarnessIcon(harnessID: "codex", displayName: "Claude Code") == "harness-openai-codex")
        #expect(acpHarnessIcon(harnessID: "claude-code", displayName: "Codex") == "harness-claude")
    }

    @Test("Leaves unknown harnesses unmatched", arguments: [
        ("", ""),
        ("custom-agent", "Workspace Assistant"),
        ("example-agent", "Camping Assistant"),
        ("customized-agent", "Specialized Assistant"),
        ("spin", "zedd"),
        ("AMPLE", "Pick"),
    ])
    func unmatched(id: String, name: String) {
        #expect(acpHarnessIcon(harnessID: id, displayName: name) == nil)
    }

    @Test("Follows the web's list order when several clients match")
    func listOrder() {
        // Claude comes before Codex, and Kilo before Roo Code.
        #expect(acpHarnessIcon(harnessID: "codex-claude", displayName: "") == "harness-claude")
        #expect(acpHarnessIcon(harnessID: "roo-code-kilo", displayName: "") == "harness-kilo-code")
    }

    @Test("Matches code points and JavaScript's whitespace, like the web regexes")
    func javaScriptSemantics() {
        // A combining mark after a word is still a boundary.
        #expect(acpHarnessIcon(harnessID: "amp\u{301}", displayName: "") == "harness-amp")
        // A non-ASCII letter is a boundary: `/i` folds only ASCII here.
        #expect(acpHarnessIcon(harnessID: "\u{E9}pi", displayName: "") == "harness-pi")
        // The Kelvin sign does not fold to "k".
        #expect(acpHarnessIcon(harnessID: "\u{212A}ilo", displayName: "") == nil)
        #expect(acpHarnessIcon(harnessID: "open\u{A0}code", displayName: "") == "harness-opencode")
        #expect(acpHarnessIcon(harnessID: "roo\u{FEFF}code", displayName: "") == "harness-roo-code")
        #expect(acpHarnessIcon(harnessID: "amazon\u{85}q", displayName: "") == nil)
    }
}
