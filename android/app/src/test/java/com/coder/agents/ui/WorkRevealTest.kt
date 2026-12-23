package com.coder.agents.ui

import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.ThreadItem
import com.coder.agents.conversation.TranscriptRow
import com.coder.agents.conversation.threadItems
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WorkRevealTest {
    private fun work(key: String) = TranscriptRow(key, "assistant", listOf("a", "b").map { MessageBlock.Tool("$key-$it", "execute", null, false) },
        expansionKeys = listOf(key, "piece:$key"))
    private fun text(key: String, role: String = "assistant") = TranscriptRow(key, role, listOf(MessageBlock.Text(key, false, false)))
    private fun items(vararg rows: TranscriptRow, open: Boolean = true): List<ThreadItem> = rows.toList().threadItems { open }

    @Test fun `the list moves only as far as needed and never past the header`() {
        assertEquals(0, revealDistance(top = 600, bottom = 900, viewportEnd = 1000))
        assertEquals(200, revealDistance(top = 600, bottom = 1200, viewportEnd = 1000))
        assertEquals(600, revealDistance(top = 600, bottom = 5000, viewportEnd = 1000))
        assertEquals(600, revealDistance(top = 600, bottom = null, viewportEnd = 1000))
        assertEquals(0, revealDistance(top = -50, bottom = null, viewportEnd = 1000))
    }

    @Test fun `older work shows its own steps and the newest also what follows while it runs`() {
        val rows = items(work("w1"), text("answer"), text("prompt", "user"), work("w2"), text("next"))
        assertEquals(OpenedWork("w1", "w1/tool:w1-b"), rows.openedWork("w1", active = true))
        assertEquals(OpenedWork("w2", threadEnd), rows.openedWork("piece:w2", active = true))
        assertEquals(OpenedWork("w2", "w2/tool:w2-b"), rows.openedWork("w2", active = false))
    }

    @Test fun `closed or missing work is left alone`() {
        assertNull(items(work("w1"), open = false).openedWork("w1", active = true))
        assertNull(items(work("w1")).openedWork("w2", active = true))
    }
}
