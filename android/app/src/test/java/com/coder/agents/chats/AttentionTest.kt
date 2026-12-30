package com.coder.agents.chats

import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AttentionTest {
    private fun row(id: String, status: ChatStatus, owner: String? = "me", parent: String? = null, archived: Boolean = false,
        waits: Boolean = false) = ChatSummary(id, "Title $id", status, Instant.EPOCH, ownerId = owner, parentId = parent,
        archived = archived, waitsForAnswer = waits)

    @Test fun `orders requires action then working then error and ignores other statuses`() {
        val rows = listOf(
            row("w", ChatStatus.Waiting), row("r1", ChatStatus.Running), row("a1", ChatStatus.RequiresAction), row("p", ChatStatus.Paused),
            row("e1", ChatStatus.Error), row("i1", ChatStatus.Interrupting), row("u", ChatStatus.Unknown("bogus")), row("a2", ChatStatus.RequiresAction),
            row("r2", ChatStatus.Running), row("e2", ChatStatus.Error),
        )
        assertEquals(listOf("a1", "a2", "r1", "i1", "r2", "e1", "e2"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `keeps input order within the same priority`() {
        val rows = listOf(row("9", ChatStatus.RequiresAction), row("1", ChatStatus.RequiresAction), row("5", ChatStatus.RequiresAction))
        assertEquals(listOf("9", "1", "5"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `blank user id selects nothing`() {
        val rows = listOf(row("a", ChatStatus.RequiresAction), row("b", ChatStatus.Error))
        assertTrue(attentionRows(rows, "").isEmpty())
        assertTrue(attentionRows(rows, "   ").isEmpty())
    }

    @Test fun `selects only chats owned by the user`() {
        val rows = listOf(row("mine", ChatStatus.Running), row("other", ChatStatus.RequiresAction, owner = "you"), row("anon", ChatStatus.Error, owner = null))
        assertEquals(listOf("mine"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `skips archived rows children and malformed ids`() {
        val rows = listOf(
            row("dead", ChatStatus.RequiresAction, archived = true),
            row("child", ChatStatus.RequiresAction, parent = "root"),
            row(".", ChatStatus.Running), row("..", ChatStatus.Running), row("a/b", ChatStatus.Running), row("x?", ChatStatus.Running),
            row("ok", ChatStatus.RequiresAction),
        )
        assertEquals(listOf("ok"), attentionRows(rows, "me").map { it.id })
    }

    @Test fun `keeps the first occurrence of a duplicate id`() {
        val rows = listOf(row("d", ChatStatus.Running), row("d", ChatStatus.RequiresAction), row("d", ChatStatus.Error),
            row("idle", ChatStatus.Waiting), row("idle", ChatStatus.Error))
        val selected = attentionRows(rows, "me")
        assertEquals(listOf("d"), selected.map { it.id })
        assertEquals(ChatStatus.Running, selected.single().status)
    }

    @Test fun `returns every row without truncation for large inputs`() {
        val rows = List(2000) { row("r$it", ChatStatus.RequiresAction) } + List(1500) { row("w$it", ChatStatus.Running) }
        val selected = attentionRows(rows, "me")
        assertEquals(3500, selected.size)
        assertEquals("r0", selected.first().id)
        assertEquals("r1999", selected[1999].id)
        assertEquals("w1499", selected.last().id)
    }

    @Test fun `answer waits join requires action without changing the server status`() {
        val rows = listOf(
            row("idle", ChatStatus.Waiting),
            row("answer", ChatStatus.Waiting, waits = true),
            row("running", ChatStatus.Running, waits = true),
            row("archived", ChatStatus.Waiting, archived = true, waits = true),
        )
        val selected = attentionRows(rows, "me")
        assertEquals(listOf("answer", "running"), selected.map { it.id })
        assertEquals(ChatStatus.Waiting, selected.first().status)
        assertEquals(ChatStatus.RequiresAction, selected.first().shownStatus)
        assertEquals(ChatStatus.Running, selected.last().shownStatus)
    }

    @Test fun `extreme server times cannot overflow an attention snapshot`() {
        val chat = JSONObject("""{"id":"c","title":"T","status":"requires_action",
            "updated_at":"+900000000-01-01T00:00:00Z","created_at":"-900000000-01-01T00:00:00Z",
            "title_updated_at":"+900000000-01-01T00:00:00Z"}""").toChatSummary()
        val snapshot = AttentionSnapshot.create("me", "host", listOf(chat))
        assertEquals(0L, snapshot.items.single().updated)
        assertNull(chat.createdAt)
        assertNull(chat.titleUpdatedAt)
    }

    @Test fun `empty input yields empty result`() {
        assertTrue(attentionRows(emptyList(), "me").isEmpty())
    }
}
