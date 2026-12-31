package com.coder.agents.ui

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class ChatListIndexTest {
    @Test fun `next chat index counts only the compact leading item`() {
        val sections = listOf(
            listOf(chat("a"), chat("b")),
            listOf(chat("c")),
        )
        assertEquals(4, chatListItemIndex(sections, "c", compact = false))
        assertEquals(5, chatListItemIndex(sections, "c", compact = true))
        assertEquals(-1, chatListItemIndex(sections, "missing", compact = true))
    }

    private fun chat(id: String) = ChatSummary(id, id, ChatStatus.Waiting, Instant.EPOCH)
}
