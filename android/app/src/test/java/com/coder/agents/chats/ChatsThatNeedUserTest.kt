package com.coder.agents.chats

import java.time.Instant
import org.junit.Assert.assertEquals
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

    private fun count(snapshot: AttentionSnapshot?, rows: List<ChatSummary>, marks: Map<String, ReadMark>, visible: String?) =
        chatsThatNeedUser(snapshot, rows, "me", marks, visible)

    /** The same number with the rows in the list and with every row hidden. */
    private fun countShownAndHidden(vararg rows: ChatSummary): Int {
        val shown = count(snapshot(*rows), rows.toList(), emptyMap(), null)
        assertEquals(shown, count(snapshot(*rows), emptyList(), emptyMap(), null))
        return shown
    }

    @Test fun `questions approvals and errors count while unread`() {
        assertEquals(1, countShownAndHidden(chat("question", ChatStatus.Running, waits = true)))
        assertEquals(1, countShownAndHidden(chat("action")))
        assertEquals(1, countShownAndHidden(chat("error", ChatStatus.Error)))
        assertEquals(0, countShownAndHidden(chat("read", unread = false)))
        assertEquals(0, countShownAndHidden(chat("finished", ChatStatus.Waiting)))
        assertEquals(0, countShownAndHidden(chat("archived", archived = true)))
    }

    @Test fun `a chat of another user does not count`() {
        assertEquals(1, countShownAndHidden(chat("mine"), chat("shared").copy(ownerId = "colleague")))
    }

    @Test fun `a chat marked as read stays read when it is hidden`() {
        val row = chat("marked")
        val snapshot = snapshot(row)
        assertEquals(0, count(snapshot, listOf(row.copy(unread = false)), read("marked", 1_001L), null))
        assertEquals(0, count(snapshot, emptyList(), read("marked", 1_001L), null))
    }

    @Test fun `a search that lists the chat or only its subagent does not change the count`() {
        val child = chat("child").copy(parentId = "parent")
        val parent = chat("parent", ChatStatus.Running, unread = false, children = listOf(child))
        assertEquals(1, countShownAndHidden(parent))
        assertEquals(1, count(snapshot(parent), listOf(parent.copy(children = emptyList())), emptyMap(), null))
        assertEquals(1, count(snapshot(parent), listOf(child), emptyMap(), null))
        assertEquals(1, count(snapshot(parent), listOf(parent.copy(children = emptyList()), child), emptyMap(), null))
        assertEquals(0, count(snapshot(parent), listOf(child.copy(unread = false)), emptyMap(), null))
    }

    @Test fun `a chat only in the snapshot counts`() {
        assertEquals(1, count(snapshot(chat("hidden")), emptyList(), emptyMap(), null))
    }

    @Test fun `a read row replaces the snapshot entry`() {
        val row = chat("listed")
        val read = row.copy(unread = false)
        assertEquals(0, count(snapshot(row), listOf(read), emptyMap(), null))
    }

    @Test fun `a new row counts without a snapshot entry`() {
        val snapshot = snapshot()
        assertEquals(1, count(snapshot, listOf(chat("new")), emptyMap(), null))
    }

    @Test fun `read marks are compared with the snapshot update time`() {
        val snapshot = snapshot(chat("hidden"))
        assertEquals(0, count(snapshot, emptyList(), read("hidden", 1_001L), null))
        assertEquals(0, count(snapshot, emptyList(), read("hidden", 1_000L), null))
        assertEquals(1, count(snapshot, emptyList(), read("hidden", 999L), null))
    }

    @Test fun `a hidden chat marked unread counts when it waits`() {
        val snapshot = snapshot(chat("waits", unread = false), chat("finished", ChatStatus.Waiting, unread = false))
        assertEquals(0, count(snapshot, emptyList(), emptyMap(), null))
        val marks = mapOf("waits" to ReadMark(false, 1_001L), "finished" to ReadMark(false, 1_001L))
        assertEquals(1, count(snapshot, emptyList(), marks, null))
    }

    @Test fun `a hidden chat counts once for its subagents`() {
        val parent = chat("parent", ChatStatus.Running, unread = false, children = listOf(chat("child-1"), chat("child-2")))
        val snapshot = snapshot(parent)
        assertEquals(1, count(snapshot, emptyList(), emptyMap(), null))
        assertEquals(1, count(snapshot, listOf(parent), emptyMap(), null))
        assertEquals(0, count(snapshot, emptyList(), emptyMap(), "parent"))
        assertEquals(1, count(snapshot, emptyList(), read("child-1", 1_001L), null))
        assertEquals(0, count(snapshot, emptyList(), read("child-1", 1_001L), "child-2"))
    }

    @Test fun `the open chat does not count`() {
        val row = chat("open")
        val snapshot = snapshot(row)
        assertEquals(0, count(snapshot, emptyList(), emptyMap(), "open"))
        assertEquals(0, count(snapshot, listOf(row), emptyMap(), "open"))
    }

    @Test fun `subagents need user count their parent once`() {
        val parent = chat("parent", unread = false, children = listOf(chat("child-1"), chat("child-2")))
        assertEquals(1, count(null, listOf(parent), emptyMap(), null))
    }

    @Test fun `a null snapshot counts rows only`() {
        val rows = listOf(chat("needs"), chat("finished", ChatStatus.Waiting))
        assertEquals(1, count(null, rows, emptyMap(), null))
    }
}
