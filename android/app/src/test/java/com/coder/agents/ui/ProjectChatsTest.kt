package com.coder.agents.ui

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectChatsTest {
    private val me = id(99)
    private fun id(number: Int) = UUID(0, number.toLong()).toString()
    private fun chat(number: Int, pin: Int? = null, owner: String = me, children: List<ChatSummary> = emptyList()) =
        ChatSummary(id(number), "Chat $number", ChatStatus.Waiting, Instant.EPOCH, ownerId = owner, pinOrder = pin, children = children)
    private fun rows(feed: List<ChatSummary>, more: Boolean = false, open: Int? = null) = ProjectChatRows(feed, more, me, open?.let(::id))

    @Test fun `own pins come first in their order and the others stay as the server sent them`() {
        val feed = listOf(chat(1), chat(2, pin = 2), chat(3, pin = 1, owner = id(98)), chat(4, pin = 1), chat(5))
        assertEquals(listOf(4, 2, 1, 3, 5).map(::id), rows(feed).shown.map { it.id })
    }

    @Test fun `ten chats show without Show all, and pins and chats with subagents count`() {
        val feed = (1..8).map { chat(it) } + chat(9, children = listOf(chat(20), chat(21))) + chat(10, pin = 1)
        assertEquals(10, rows(feed).shown.size)
        assertFalse(rows(feed).showsAll)
        assertTrue(rows(feed, more = true).showsAll)
        val eleven = rows(feed + chat(11))
        assertEquals(10, eleven.shown.size)
        assertEquals(id(10), eleven.shown.first().id)
        assertTrue(eleven.showsAll)
    }

    @Test fun `the open chat has the fill only while its row shows`() {
        val feed = (1..11).map { chat(it, children = if (it == 2) listOf(chat(20)) else emptyList()) }
        assertEquals(id(3), rows(feed, open = 3).chosen)
        assertEquals(id(2), rows(feed, open = 20).chosen)
        assertNull(rows(feed, open = 11).chosen)
        assertNull(rows(feed).chosen)
    }

    @Test fun `the project of a new page opens once and stays closed`() {
        val expansion = ProjectExpansion()
        expansion.follow("p", null, "p")
        assertTrue(expansion.isExpanded("p"))
        expansion.toggle("p")
        expansion.follow("p", null, "p")
        assertFalse(expansion.isExpanded("p"))
        // A chat of it opens.
        expansion.follow("p", "c", "p")
        assertTrue(expansion.isExpanded("p"))
        expansion.toggle("p")
        expansion.follow("p", "c", "p")
        assertFalse(expansion.isExpanded("p"))
        assertEquals(setOf("p"), expansion.known)
    }

    @Test fun `a chat opens its project when the project is known`() {
        val expansion = ProjectExpansion()
        expansion.follow(null, "c", null)
        assertTrue(expansion.known.isEmpty())
        expansion.follow(null, "c", "p")
        assertTrue(expansion.isExpanded("p"))
        expansion.toggle("p")
        expansion.follow(null, null, null)
        expansion.follow(null, "c", "p")
        assertTrue(expansion.isExpanded("p"))
    }

    @Test fun `several projects are open at once`() {
        val expansion = ProjectExpansion()
        expansion.toggle("a")
        expansion.follow("b", null, "b")
        assertTrue(expansion.isExpanded("a"))
        expansion.expand("a")
        assertTrue(expansion.isExpanded("a"))
        expansion.toggle("a")
        assertFalse(expansion.isExpanded("a"))
        assertTrue(expansion.isExpanded("b"))
    }
}
