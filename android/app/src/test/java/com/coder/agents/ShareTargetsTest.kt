package com.coder.agents

import org.junit.Assert.assertEquals
import org.junit.Test

class ShareTargetsTest {
    @Test fun `enables only disabled chat shortcuts for saved accounts`() {
        val pinned = listOf(
            "chat:open:first" to false,
            "chat:other:second" to false,
            "chat:signed-out:third" to false,
            "chat:open:already" to true,
            "needs_you" to false,
        )

        assertEquals(
            listOf("chat:open:first", "chat:other:second"),
            shortcutIdsToEnable(pinned, setOf("open", "other")),
        )
    }

    @Test fun `enables nothing when every saved shortcut is enabled`() {
        val pinned = listOf("chat:open:first" to true)

        assertEquals(emptyList<String>(), shortcutIdsToEnable(pinned, setOf("open")))
    }
}
