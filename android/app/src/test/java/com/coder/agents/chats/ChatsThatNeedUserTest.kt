package com.coder.agents.chats

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatsThatNeedUserTest {
    private fun chat(
        id: String,
        status: ChatStatus = ChatStatus.RequiresAction,
        unread: Boolean = true,
        archived: Boolean = false,
        waits: Boolean = false,
        children: List<ChatSummary> = emptyList(),
    ) = ChatSummary(
        id = id,
        title = "Title $id",
        status = status,
        updatedAt = Instant.EPOCH,
        ownerId = "me",
        unread = unread,
        archived = archived,
        waitsForAnswer = waits,
        children = children,
    )

    private fun snapshot(vararg rows: ChatSummary, updated: Long = 1_000L) =
        AttentionSnapshot.create("account", "host", rows.toList(), updated, waitingChats(rows.toList(), "me"))

    private fun read(id: String, at: Long) = mapOf(id to ReadMark(true, at))

    @Test fun `needs user includes questions action and errors only while unread`() {
        val question = chat("question", ChatStatus.Running, waits = true)
        val action = chat("action")
        val error = chat("error", ChatStatus.Error)
        assertTrue(question.needsUser)
        assertTrue(action.needsUser)
        assertTrue(error.needsUser)
        assertFalse(action.copy(unread = false).needsUser)
        assertFalse(chat("finished", ChatStatus.Waiting).needsUser)
        assertFalse(chat("archived", archived = true).needsUser)
    }

    @Test fun `a chat only in the snapshot counts`() {
        assertEquals(1, chatsThatNeedUser(snapshot(chat("hidden")), emptyList(), emptyMap(), null))
    }

    @Test fun `a read row replaces the snapshot entry`() {
        val row = chat("listed")
        val read = row.copy(unread = false)
        assertEquals(0, chatsThatNeedUser(snapshot(row), listOf(read), emptyMap(), null))
    }

    @Test fun `a new row counts without a snapshot entry`() {
        val snapshot = snapshot()
        assertEquals(1, chatsThatNeedUser(snapshot, listOf(chat("new")), emptyMap(), null))
    }

    @Test fun `read marks are compared with the snapshot update time`() {
        val snapshot = snapshot(chat("hidden"))
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), read("hidden", 1_001L), null))
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), read("hidden", 1_000L), null))
        assertEquals(1, chatsThatNeedUser(snapshot, emptyList(), read("hidden", 999L), null))
    }

    @Test fun `a hidden chat marked unread counts when it waits`() {
        val snapshot = snapshot(chat("waits", unread = false), chat("finished", ChatStatus.Waiting, unread = false))
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), emptyMap(), null))
        val marks = mapOf("waits" to ReadMark(false, 1_001L), "finished" to ReadMark(false, 1_001L))
        assertEquals(1, chatsThatNeedUser(snapshot, emptyList(), marks, null))
    }

    @Test fun `a hidden chat counts once for its subagents`() {
        val parent = chat("parent", ChatStatus.Running, unread = false, children = listOf(chat("child-1"), chat("child-2")))
        val snapshot = snapshot(parent)
        assertEquals(1, chatsThatNeedUser(snapshot, emptyList(), emptyMap(), null))
        assertEquals(1, chatsThatNeedUser(snapshot, listOf(parent), emptyMap(), null))
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), emptyMap(), "parent"))
        assertEquals(1, chatsThatNeedUser(snapshot, emptyList(), read("child-1", 1_001L), null))
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), read("child-1", 1_001L), "child-2"))
    }

    @Test fun `the open chat does not count`() {
        val row = chat("open")
        val snapshot = snapshot(row)
        assertEquals(0, chatsThatNeedUser(snapshot, emptyList(), emptyMap(), "open"))
        assertEquals(0, chatsThatNeedUser(snapshot, listOf(row), emptyMap(), "open"))
    }

    @Test fun `subagents need user count their parent once`() {
        val parent = chat("parent", unread = false, children = listOf(chat("child-1"), chat("child-2")))
        assertEquals(1, chatsThatNeedUser(null, listOf(parent), emptyMap(), null))
    }

    @Test fun `a null snapshot counts rows only`() {
        val rows = listOf(chat("needs"), chat("finished", ChatStatus.Waiting))
        assertEquals(1, chatsThatNeedUser(null, rows, emptyMap(), null))
    }
}
