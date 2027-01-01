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

    private fun message(id: Long, queued: Long? = null, text: String = "") =
        """{"type":"message","message":{"id":$id,"role":"user","queued_message_id":$queued,"content":[{"type":"text","text":"$text"}]}}"""

    private fun queue(version: Long?, vararg rows: Pair<Long, String>) =
        """{"type":"queue_update","snapshot_version":$version,"queued_messages":[${rows.joinToString { (id, text) ->
            """{"id":$id,"busy_behavior":"queue","content":[{"type":"text","text":"$text"}]}""" }}]}"""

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
        assertEquals(8L, later.frame("[${queue(null, 8L to "after")}]").shownQueue.single().id)
    }

    @Test fun `user echo takes over a pending bubble without losing a later send or displaying a replay twice`() {
        val first = state.send("first")
        assertEquals(listOf(5L, firstPendingId), first.shownMessages.map { it.id })
        assertEquals(state.messages, first.messages)
        val second = first.send("second")
        assertEquals(listOf(firstPendingId - 1, 3L), second.shownQueue.map { it.id })
        val progress = second.frame("[${message(6, text = "first")},${message(6, text = "first")}]")
        assertEquals(listOf(5L, 6L), progress.shownMessages.map { it.id })
        assertEquals(second.shownQueue, progress.shownQueue)
        assertEquals(listOf(9L, 3L), progress.frame("[${queue(null, 9L to "second", 3L to "queued")}]").shownQueue.map { it.id })
    }

    @Test fun `one confirmation regardless of whether delivery or queue update arrives first`() {
        val pending = state.send("a", true, true).send("b", true, true)
        val queue = queue(null, 3L to "queued", 4L to "a")
        for (frame in listOf("[${message(6, 4, "a")},$queue]", "[$queue,${message(6, 4, "a")}]")) {
            val delivered = pending.frame(frame).nextVisit().frame(frame)
            assertEquals(listOf(3L, firstPendingId - 1), delivered.shownQueue.map { it.id })
            val last = delivered.frame("[${message(7, 3)},${rows()}]")
            assertEquals(firstPendingId - 1, last.shownQueue.single().id)
            assertTrue(last.frame("[${message(8, 7, "b")}]").shownQueue.isEmpty())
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

    private val running = ConversationState.seed("c", JSONObject("""{"snapshot_version":1,"messages":[{"id":10,"role":"user"}]}"""))
    private val replied = 100_000L
    private val early = replied + unconfirmedSendDelay - 1
    private val late = replied + unconfirmedSendDelay

    private fun ConversationState.accept(token: Long, reply: String = "") =
        copy(pending = pending.accepted(token, AcceptedSend(SendResult.decode(reply), version, replied), messages))

    private fun queued(id: Long) = """{"queued":true,"queued_message":{"id":$id}}"""

    private val ConversationState.texts get() = shownQueue.map { (it.content.blocks.single() as MessageBlock.Text).value }
    private val ConversationState.waiting get() = shownQueue.count { it.id.isPendingId() }

    @Test fun `another device does not end this send`() {
        val sent = running.send("mine", busy = true, after = true)
        val other = sent.frame("[${queue(2, 500L to "other")}]").frame("[${message(11, text = "more")}]")
        assertEquals(listOf("other", "mine"), other.texts)
        val named = sent.accept(firstPendingId, queued(501)).frame("[${queue(1, 500L to "mine")}]")
        assertEquals(1, named.waiting)
        val both = named.frame("[${queue(2, 500L to "mine", 501L to "mine")}]", late)
        assertEquals(listOf(500L, 501L), both.shownQueue.map { it.id })
        assertFalse(both.pending.lostSend)
    }

    @Test fun `the late result of a failed or dropped send does not end the next one`() {
        val first = running.send("first", busy = true, after = true)
        val failed = first.copy(pending = first.pending.failed(firstPendingId)).send("second", busy = true, after = true)
        val dropped = first.copy(pending = first.pending.edit(10, TurnInput("edited")).failed(firstPendingId - 1)).send("second", busy = true, after = true)
        for (state in listOf(failed, dropped)) {
            val next = state.frame("[${queue(2, 500L to "first")}]")
            assertEquals(listOf("first", "second"), next.texts)
            assertEquals(1, next.waiting)
        }
    }

    @Test fun `a lost send ends with a notice and the others stay`() {
        val sent = running.send("first", busy = true, after = true).send("second", busy = true, after = true)
            .accept(firstPendingId, queued(500)).accept(firstPendingId - 1, queued(501))
        val soon = sent.frame("[${queue(3, 501L to "second")}]", early)
        assertEquals(listOf("second", "first"), soon.texts)
        assertFalse(soon.pending.lostSend)
        val lost = soon.frame("[${queue(4, 501L to "second")}]", late)
        assertEquals(listOf(501L), lost.shownQueue.map { it.id })
        assertTrue(lost.pending.lostSend)
        val next = lost.frame("[${message(12, 501, "second")},${queue(5)}]", late)
        assertTrue(next.pending.lostSend)
        assertFalse(next.send("third").pending.lostSend)
        assertFalse(next.nextVisit().pending.lostSend)
        assertFalse(next.reopened().pending.lostSend)
    }

    @Test fun `a lost message in an idle chat leaves the transcript and the notice goes when it arrives`() {
        val sent = running.send("mine").accept(firstPendingId, """{"queued":false,"message":{"id":11}}""")
        assertEquals(listOf(10L, firstPendingId), sent.shownMessages.map { it.id })
        val lost = sent.frame("[${queue(2)}]", late)
        assertEquals(listOf(10L), lost.shownMessages.map { it.id })
        assertTrue(lost.frame("[${message(12, text = "mine")}]").pending.lostSend)
        val arrived = lost.frame("[${message(11, text = "mine")}]")
        assertEquals(listOf(10L, 11L), arrived.shownMessages.map { it.id })
        assertFalse(arrived.pending.lostSend)
        val row = running.send("mine", busy = true, after = true).accept(firstPendingId, queued(500)).frame("[${queue(2)}]", late)
        assertTrue(row.pending.lostSend)
        assertFalse(row.frame("[${queue(3, 500L to "mine")}]", late).pending.lostSend)
        assertFalse(row.frame("[${message(11, 500, "mine")}]").pending.lostSend)
    }

    @Test fun `only a newer queue ends a send`() {
        val sent = running.copy(version = 5).send("mine", busy = true, after = true).accept(firstPendingId, queued(500))
        val same = sent.frame("[${queue(5)}]", late).frame("[${queue(null)}]", late).frame("[${rows()}]", late)
        assertEquals(1, same.waiting)
        assertFalse(same.pending.lostSend)
        val unanswered = running.send("mine", busy = true, after = true).frame("[${queue(9)}]", late)
        assertEquals(1, unanswered.waiting)
    }

    @Test fun `a reply without a name matches by content and ends without a notice`() {
        for (reply in listOf("", "{}", """{"queued":true,"queued_message":null}""")) {
            val sent = running.send("mine", busy = true, after = true).accept(firstPendingId, reply)
            assertEquals(0, sent.frame("[${queue(1, 500L to "mine")}]").waiting)
            val kept = sent.frame("[${queue(1, 500L to "other")}]", late)
            assertEquals(1, kept.waiting)
            val ended = kept.frame("[${queue(2, 500L to "other")}]", late)
            assertEquals(listOf("other"), ended.texts)
            assertFalse(ended.pending.lostSend)
        }
    }

    @Test fun `a result before its reply shows once`() {
        val row = running.send("mine", busy = true, after = true).frame("[${queue(2, 500L to "mine")}]")
        assertEquals(listOf(500L), row.accept(firstPendingId, queued(500)).shownQueue.map { it.id })
        val changed = running.send("mine").frame("[${message(11, text = "as stored")}]")
        assertEquals(listOf(10L, 11L, firstPendingId), changed.shownMessages.map { it.id })
        val named = changed.accept(firstPendingId, """{"message":{"id":11}}""")
        assertEquals(listOf(10L, 11L), named.shownMessages.map { it.id })
    }

    @Test fun `a message that arrives after a long time in the background brings no notice`() {
        val sent = running.send("mine").accept(firstPendingId, """{"message":{"id":11}}""").nextVisit().reopened()
        val back = sent.frame("[${message(11, text = "mine")},${queue(4)}]", late + 600_000)
        assertEquals(listOf(10L, 11L), back.shownMessages.map { it.id })
        assertFalse(back.pending.lostSend)
    }
}
