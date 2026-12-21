package com.coder.agents.chats

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AttentionTest {
    private fun row(id: String, status: String, owner: String? = "me", parent: String? = null, archived: Boolean = false) =
        ChatSummary(id, "Title $id", status, Instant.EPOCH, ownerId = owner, parentId = parent, archived = archived)

    @Test fun `orders requires action then working then error and ignores other statuses`() {
        val rows = listOf(
            row("w", "waiting"), row("r1", "running"), row("a1", "requires_action"), row("p", "paused"),
            row("e1", "error"), row("i1", "interrupting"), row("u", "bogus"), row("a2", "requires_action"),
            row("r2", "running"), row("e2", "error"),
        )
        assertEquals(listOf("a1", "a2", "r1", "i1", "r2", "e1", "e2"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `keeps input order within the same priority`() {
        val rows = listOf(row("9", "requires_action"), row("1", "requires_action"), row("5", "requires_action"))
        assertEquals(listOf("9", "1", "5"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `blank user id selects nothing`() {
        val rows = listOf(row("a", "requires_action"), row("b", "error"))
        assertTrue(attentionRows(rows, "").isEmpty())
        assertTrue(attentionRows(rows, "   ").isEmpty())
    }

    @Test fun `selects only chats owned by the user`() {
        val rows = listOf(row("mine", "running"), row("other", "requires_action", owner = "you"), row("anon", "error", owner = null))
        assertEquals(listOf("mine"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `skips archived rows children and malformed ids`() {
        val rows = listOf(
            row("dead", "requires_action", archived = true),
            row("child", "requires_action", parent = "root"),
            row(".", "running"), row("..", "running"), row("a/b", "running"), row("x?", "running"),
            row("ok", "requires_action"),
        )
        assertEquals(listOf("ok"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `keeps the first occurrence of a duplicate id`() {
        val rows = listOf(row("d", "running"), row("d", "requires_action"), row("d", "error"),
            row("idle", "waiting"), row("idle", "error"))
        val selected = attentionRows(rows, "me")
        assertEquals(listOf("d"), selected.map { it.id })
        assertEquals("running", selected.single().status)
    }

    @Test fun `returns every row without truncation for large inputs`() {
        val rows = List(2000) { row("r$it", "requires_action") } + List(1500) { row("w$it", "running") }
        val selected = attentionRows(rows, "me")
        assertEquals(3500, selected.size)
        assertEquals("r0", selected.first().id)
        assertEquals("r1999", selected[1999].id)
        assertEquals("w1499", selected.last().id)
    }

    @Test fun `empty input yields empty result`() {
        assertTrue(attentionRows(emptyList(), "me").isEmpty())
    }
}
