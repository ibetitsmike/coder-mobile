package com.coder.agents.conversation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PendingTurnsTest {
    private val state = ConversationState.seed("c", JSONObject("""{"snapshot_version":8,"messages":[{"id":5,"role":"assistant"}],
        "queued_messages":[{"id":3,"busy_behavior":"queue","content":[{"type":"text","text":"queued"}]}]}"""))

    private fun ConversationState.send(text: String, busy: Boolean = false, after: Boolean = false) =
        copy(pending = pending.send(TurnInput(text), after, busy, queue))

    private fun ConversationState.change(change: QueueChange) = copy(pending = pending.change(change, queue))

    private fun message(id: Long, queued: Long? = null) = """{"type":"message","message":{"id":$id,"role":"user","queued_message_id":$queued}}"""

    private fun rows(vararg ids: Long) = """{"type":"queue_update","queued_messages":[${ids.joinToString { """{"id":$it,"busy_behavior":"queue"}""" }}]}"""

    private val transcript = state.frame("""[${message(6)},
        {"type":"message","message":{"id":7,"role":"assistant"}},
        {"type":"message_part","message_part":{"part":{"type":"text","text":"live"}}}]""")
    private val reset = """{"type":"history_reset","snapshot_version":9,"history_reset":{"from_message_id":6}}"""

    private fun ConversationState.edit() = copy(pending = pending.edit(6, TurnInput("new")))

    @Test fun `history edit hides later rows and live parts without destroying unconfirmed server state`() {
        val changed = transcript.edit()
        assertEquals(listOf(5L, firstPendingId), changed.shownMessages.map { it.id })
        assertEquals("new", changed.shownMessages.last().content.markdown)
        assertTrue(changed.shownLive.blocks.isEmpty())
        assertEquals(transcript.messages, changed.messages)
        val incoming = changed.frame("""[{"type":"message_part","message_part":{"part":{"type":"text","text":" update"}}}]""")
        assertTrue(incoming.shownLive.blocks.isEmpty())
        val rollback = incoming.copy(pending = incoming.pending.failed(firstPendingId))
        assertEquals(transcript.messages, rollback.shownMessages)
        assertEquals("live update", (rollback.shownLive.blocks.single() as MessageBlock.Text).value)
    }

    @Test fun `replacement requires reset and a newer user row not a queue receipt or an unrelated echo`() {
        val edit = transcript.edit().frame("[${rows(3, 4)},${message(8)}]")
        assertEquals(firstPendingId, edit.shownMessages.last().id)
        val afterReset = edit.frame("""[$reset,{"type":"message","message":{"id":9,"role":"assistant"}}]""")
        assertEquals(listOf(5L, firstPendingId), afterReset.shownMessages.map { it.id })
        val accepted = afterReset.frame("[$reset,${message(10)},${message(10)}]")
        assertEquals(listOf(5L, 9L, 10L), accepted.shownMessages.map { it.id })
        assertEquals(accepted.shownMessages, accepted.pending.failed(firstPendingId).messages(accepted.messages))
        val batched = transcript.edit().frame("[$reset,${message(10)}]")
        assertEquals(listOf(5L, 10L), batched.shownMessages.map { it.id })
    }

    @Test fun `edit supersedes pending sends but not queue row changes or a later submitted turn`() {
        val edit = transcript.send("direct").send("queued").change(QueueChange.Delete(3)).edit()
        assertEquals(listOf(5L, firstPendingId - 3), edit.shownMessages.map { it.id })
        assertTrue(edit.shownQueue.isEmpty())
        val later = edit.send("after").frame("[$reset,${message(11)}]")
        assertEquals(listOf(5L, 11L), later.shownMessages.map { it.id })
        assertEquals(firstPendingId - 4, later.shownQueue.single().id)
        assertEquals(8L, later.frame("[${rows(8)}]").shownQueue.single().id)
    }

    @Test fun `user echo takes over a pending bubble without losing a later send or displaying a replay twice`() {
        val first = state.send("first")
        assertEquals(listOf(5L, firstPendingId), first.shownMessages.map { it.id })
        assertEquals(state.messages, first.messages)
        val second = first.send("second")
        assertEquals(listOf(firstPendingId - 1, 3L), second.shownQueue.map { it.id })
        val progress = second.frame("[${message(6)},${message(6)}]")
        assertEquals(listOf(5L, 6L), progress.shownMessages.map { it.id })
        assertEquals(second.shownQueue, progress.shownQueue)
        assertEquals(listOf(9L, 3L), progress.frame("[${rows(9, 3)}]").shownQueue.map { it.id })
    }

    @Test fun `one confirmation regardless of whether delivery or queue update arrives first`() {
        val pending = state.send("a", true, true).send("b", true, true)
        for (frame in listOf("[${message(6, 4)},${rows(3, 4)}]", "[${rows(3, 4)},${message(6, 4)}]")) {
            val delivered = pending.frame(frame).nextVisit().frame(frame)
            assertEquals(listOf(3L, firstPendingId - 1), delivered.shownQueue.map { it.id })
            val last = delivered.frame("[${message(7, 3)},${rows()}]")
            assertEquals(firstPendingId - 1, last.shownQueue.single().id)
            assertTrue(last.frame("[${message(8, 7)}]").shownQueue.isEmpty())
        }
    }

    @Test fun `idle after-turn waits behind a queue head and edited steer holds later steer`() {
        val after = state.send("a", after = true)
        assertEquals(listOf(3L, firstPendingId), after.shownQueue.map { it.id })
        val edited = state.frame("""[{"type":"queue_update","queued_messages":[
            {"id":7,"busy_behavior":"steer","editing_since":"time"},{"id":3,"busy_behavior":"queue"}]}]""")
        assertEquals(listOf(7L, firstPendingId, 3L), edited.send("later").shownQueue.map { it.id })
        assertTrue(edited.send("later").shownMessages.none { it.id.isPendingId() })
        assertEquals(firstPendingId, state.frame("[${rows()}]").send("direct", after = true).shownMessages.last().id)
    }

    @Test fun `rollback selects the original request not an action superseding it`() {
        val begin = state.change(QueueChange.Edit(3, true))
        assertTrue(begin.shownQueue.single().editing)
        val saved = begin.change(QueueChange.Edit(3, false, TurnInput("replacement")))
        val rollback = saved.copy(pending = saved.pending.failed(firstPendingId))
        assertFalse(rollback.shownQueue.single().editing)
        assertEquals("replacement", (rollback.shownQueue.single().content.blocks.single() as MessageBlock.Text).value)
        assertEquals(state.queue, rollback.pending.failed(firstPendingId - 1).queue(state.queue))
        assertEquals("steer", begin.change(QueueChange.Promote(3)).shownQueue.single().behavior)
        assertTrue(begin.change(QueueChange.Delete(3)).shownQueue.isEmpty())
    }

    @Test fun `queue edits clear on server confirmation and are not reapplied to a later update`() {
        val begin = state.change(QueueChange.Edit(3, true))
        val updated = begin.frame("""[{"type":"queue_update","queued_messages":[{"id":3,"busy_behavior":"queue","editing_since":"time"}]}]""")
        assertTrue(updated.shownQueue.single().editing)
        assertFalse(updated.frame("[${rows(3)}]").shownQueue.single().editing)
        val gone = state.change(QueueChange.Promote(3)).frame("[${rows()}]")
        assertTrue(gone.shownQueue.isEmpty())
        assertEquals("queue", gone.frame("[${rows(3)}]").shownQueue.single().behavior)
    }
}
