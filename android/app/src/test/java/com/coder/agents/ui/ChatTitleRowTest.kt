package com.coder.agents.ui

import androidx.compose.ui.unit.dp
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatTitleRowTest {
    @Test fun `title row needs a compact window tall enough and no search`() {
        assertFalse(hasChatTitleRow(479.dp, searching = false, pane = false))
        assertTrue(hasChatTitleRow(480.dp, searching = false, pane = false))
        assertFalse(hasChatTitleRow(915.dp, searching = true, pane = false))
        assertFalse(hasChatTitleRow(915.dp, searching = false, pane = true))
    }

    @Test fun `next chat index counts only the compact leading items`() {
        val sections = listOf(
            listOf(chat("a"), chat("b")),
            listOf(chat("c")),
        )
        assertEquals(4, chatListItemIndex(sections, "c", compact = false, titleRow = false))
        assertEquals(5, chatListItemIndex(sections, "c", compact = true, titleRow = false))
        assertEquals(6, chatListItemIndex(sections, "c", compact = true, titleRow = true))
        assertEquals(-1, chatListItemIndex(sections, "missing", compact = true, titleRow = true))
    }

    private fun chat(id: String) = ChatSummary(id, id, ChatStatus.Waiting, Instant.EPOCH)
}
