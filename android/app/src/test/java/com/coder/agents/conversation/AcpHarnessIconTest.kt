package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AcpHarnessIconTest {
    // acpHarnessIcon.test.ts.
    @Test fun `known agents have a logo by ID or name`() {
        for ((client, icon) in mapOf("Claude Code" to "claude", "codex-acp" to "openai-codex", "Open Code" to "opencode",
            "open_code" to "opencode", "amp" to "amp", "Charm Crush" to "charm-crush", "Roo-Code" to "roo-code",
            "Amazon Q" to "amazon-q", "pi-acp" to "pi", "Zed Agent" to "zed")) {
            assertEquals(client, "/icon/$icon.svg", acpHarnessIcon(client, "Workspace Assistant"))
            assertEquals(client, "/icon/$icon.svg", acpHarnessIcon("custom-agent", client))
        }
    }

    @Test fun `the ID decides before the name and the web's order decides between agents`() {
        assertEquals("/icon/openai-codex.svg", acpHarnessIcon("codex", "Claude Code"))
        assertEquals("/icon/claude.svg", acpHarnessIcon("codex-claude", ""))
    }

    @Test fun `short names match only as whole words`() {
        for (name in listOf("example", "pipeline", "amplifier", "resized", "")) assertNull(name, acpHarnessIcon(name, name))
    }
}
