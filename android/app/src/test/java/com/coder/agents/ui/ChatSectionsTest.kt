package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.chats.ChatListGroupBy
import com.coder.agents.chats.decodeChatPage
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class ChatSectionsTest {
    private val today = LocalDate.of(2026, 12, 21)

    private fun rows(vararg chats: String) = decodeChatPage(chats.joinToString(",", "[", "]")).rows
    private fun chat(id: String, status: String = "waiting", daysAgo: Long = 0, owner: String = "me", pin: Int = 0): String {
        val updated = today.minusDays(daysAgo).atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant()
        return """{"id":"$id","title":"$id","status":"$status","owner_id":"$owner","pin_order":$pin,"updated_at":"$updated"}"""
    }
    private fun sections(groupBy: ChatListGroupBy, vararg chats: String) =
        grouped(rows(*chats), today, groupBy, "me").map { (heading, rows) -> heading to rows.map { it.id } }

    @Test fun `status sections keep the web order whatever order chats arrive in`() {
        assertEquals(listOf(
            R.string.chat_row_requires_action to listOf("ask"),
            R.string.working to listOf("run"),
            R.string.conversation_interrupting to listOf("stop"),
            R.string.chat_row_idle to listOf("idle", "future"),
            R.string.chat_row_paused to listOf("paused"),
        ), sections(ChatListGroupBy.ChatStatus, chat("paused", "paused"), chat("idle"), chat("stop", "interrupting"),
            chat("run", "running"), chat("future", "new_status"), chat("ask", "requires_action")))
    }

    @Test fun `pinned chats lead in pin order and shared chats never join them`() {
        assertEquals(listOf(
            R.string.chat_pinned to listOf("first", "second"),
            R.string.chat_shared to listOf("theirs"),
            R.string.chat_yesterday to listOf("mine"),
        ), sections(ChatListGroupBy.Date, chat("mine", daysAgo = 1), chat("theirs", owner = "other", pin = 1),
            chat("second", pin = 2), chat("first", daysAgo = 30, pin = 1)))
    }
}
