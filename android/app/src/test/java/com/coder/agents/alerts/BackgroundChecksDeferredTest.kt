package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class BackgroundChecksDeferredTest {
    @Test fun `failed and excess finished chats are deferred`() {
        val chats = (1..5).map { index ->
            ChatSummary("chat$index", "Build", ChatStatus.Waiting, Instant.EPOCH, ownerId = "me")
        }
        assertEquals(setOf("chat2", "chat4", "chat5"), deferredChatIds(chats, setOf("chat2")))
        assertEquals(setOf("chat4", "chat5"), deferredChatIds(chats, emptySet()))
    }

    private fun chat(id: String, status: ChatStatus = ChatStatus.Running, waits: Boolean = false) =
        ChatSummary(id, "Build", status, Instant.EPOCH, ownerId = "me", waitsForAnswer = waits)

    @Test fun `finished reads come first and share the pending read limit`() {
        val finished = listOf(chat("finished1", ChatStatus.Waiting), chat("finished2", ChatStatus.Paused))
        val rows = (1..5).map { chat("running$it", waits = true) } + finished
        assertEquals(listOf("finished1", "finished2", "running1"),
            pendingReadChats(rows, finished, emptySet(), firstCheck = false).map { it.id })
    }

    @Test fun `running reads require a flag and marked reads come last`() {
        val rows = listOf(chat("plain"), chat("waiting", waits = true), chat("marked", waits = true),
            chat("markedPlain"), chat("interrupting", ChatStatus.Interrupting, waits = true))
        assertEquals(listOf("waiting", "interrupting", "marked"),
            pendingReadChats(rows, emptyList(), setOf("marked", "markedPlain"), firstCheck = false).map { it.id })
    }

    @Test fun `marked running reads share the limit after unmarked reads`() {
        val finished = listOf(chat("finished", ChatStatus.Waiting))
        val rows = listOf(chat("marked1", waits = true), chat("plain1", waits = true),
            chat("marked2", waits = true), chat("plain2", waits = true)) + finished
        val marked = setOf("marked1", "marked2")
        assertEquals(listOf("finished", "plain1", "plain2"),
            pendingReadChats(rows, finished, marked, firstCheck = false).map { it.id })
        assertEquals(listOf("finished", "plain1", "marked1"),
            pendingReadChats(rows.filterNot { it.id == "plain2" }, finished, marked, firstCheck = false).map { it.id })
    }

    @Test fun `the first check does not read running chats`() {
        val rows = listOf(chat("running", waits = true), chat("finished", ChatStatus.Waiting))
        assertEquals(listOf("finished"),
            pendingReadChats(rows, listOf(rows[1]), emptySet(), firstCheck = true).map { it.id })
    }
}
