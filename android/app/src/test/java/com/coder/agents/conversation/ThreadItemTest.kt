package com.coder.agents.conversation

import org.junit.Assert.*
import org.junit.Test

class ThreadItemTest {
    private fun tool(id: String, name: String = "execute") = MessageBlock.Tool(id, name, null, false)
    private fun thought(text: String) = MessageBlock.Text(text, true, false)
    private val pills = TurnPills(emptyList(), emptyList())
    private fun work(vararg blocks: MessageBlock, live: Boolean = false) = TranscriptRow("work:1", "assistant", blocks.toList(),
        live = live, pills = pills, expansionKeys = listOf("work:1"))
    private fun TranscriptRow.steps() = listOf(this).threadItems { true }.filterIsInstance<ThreadItem.Step>()

    @Test fun `only an expanded summary spreads over several items`() {
        val answer = TranscriptRow("2", "assistant", listOf(MessageBlock.Text("Done.", false, false)))
        val rows = listOf(work(tool("a"), tool("b")), answer)
        val closed = rows.threadItems { false }
        assertEquals(listOf("work:1", "2"), closed.map { it.key })
        assertFalse(closed.any { it.joined })
        val open = rows.threadItems { true }
        assertEquals(listOf("work:1", "work:1/tool:a", "work:1/tool:b", "2"), open.map { it.key })
        assertEquals(listOf(true, true, false, false), open.map { it.joined })
        assertFalse((open.last() as ThreadItem.Row).expanded)
    }

    @Test fun `the last visible step ends the card and shows the sources`() {
        val steps = work(tool("a"), thought("Next"), MessageBlock.Citations, live = true).steps()
        assertEquals(listOf(true, false), steps.map { it.joined })
        assertEquals(listOf(null, pills), steps.map { it.pills })
        assertEquals(listOf(false, false), steps.map { it.endsLive })
        assertEquals(listOf(false, true), work(tool("a"), thought("Next"), live = true).steps().map { it.endsLive })
        val header = listOf(work(MessageBlock.Citations)).threadItems { true }.single()
        assertFalse(header.joined)
    }

    @Test fun `a repeated call ID still gives every step its own key`() {
        val keys = work(tool("a"), tool("a"), tool("a#1"), tool("a")).steps().map { it.key }
        assertEquals(4, keys.toSet().size)
    }

    @Test fun `an older page and a new step keep the keys of the steps between them`() {
        val before = work(tool("b"), thought("One"), thought("Two")).steps().map { it.key }
        val after = work(thought("Zero"), tool("a"), tool("b"), thought("One"), thought("Two"), tool("c")).steps().map { it.key }
        assertEquals(before, after.subList(2, 5))
    }

    @Test fun `a user message knows the user messages around it`() {
        fun row(key: String, role: String) = TranscriptRow(key, role, emptyList())
        val rows = listOf(row("1", "user"), row("2", "assistant"), row("3", "user"), work(tool("a")), row("5", "user"))
        assertEquals(mapOf("1" to MessageNeighbors(null, "3"), "3" to MessageNeighbors("1", "5"), "5" to MessageNeighbors("3", null)),
            rows.messageNeighbors())
        assertEquals(mapOf("1" to MessageNeighbors(null, null)), rows.take(2).messageNeighbors())
    }

    @Test fun `the files of a message are at the message or at the end of its turn`() {
        fun message(id: Long, role: String) = ChatMessage(id, role, MessageContent())
        fun row(id: Long, role: String, pills: TurnPills? = null) = TranscriptRow("$id", role, emptyList(), messageId = id, pills = pills)
        val files = TurnPills(emptyList(), listOf(ChatAttachment("a.txt", "text/plain", "a")))
        val history = listOf(message(1, "user"), message(2, "assistant"), message(3, "tool"), message(4, "assistant"),
            message(5, "user"), message(6, "assistant"))
        val rows = listOf(row(1, "user"), work(tool("a")), row(4, "assistant", files), row(5, "user"), row(6, "assistant"))
        assertEquals("1", rows.rowWithFiles(1, history))
        assertEquals("4", rows.rowWithFiles(2, history))
        // The turn still runs, so its files are in the answer.
        assertEquals("6", rows.rowWithFiles(6, history))
        // The prompt of the turn is on an older page.
        assertEquals("4", rows.drop(1).rowWithFiles(2, history.drop(1)))
        val unsent = TranscriptRow("pending", "user", emptyList())
        assertEquals("4", (rows.subList(1, 3) + unsent).rowWithFiles(2, history.subList(1, 4)))
        assertNull(emptyList<TranscriptRow>().rowWithFiles(1, history))
    }

    @Test fun `the files of expanded work are at its last step`() {
        val files = TurnPills(emptyList(), listOf(ChatAttachment("a.txt", "text/plain", "a")))
        val rows = listOf(work(tool("a"), tool("b")).copy(pills = files))
        assertEquals("work:1", rows.threadItems { false }.itemWithFiles("work:1"))
        assertEquals("work:1/tool:b", rows.threadItems { true }.itemWithFiles("work:1"))
        assertEquals("work:1", listOf(work(tool("a"))).threadItems { true }.itemWithFiles("work:1"))
    }
}
