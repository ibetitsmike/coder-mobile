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
    private fun rows(feed: List<ChatSummary>, more: Boolean = false) = ProjectChatRows(feed, more, me)
    private fun items(feed: List<ChatSummary>) = projectChatItems(rows(feed), failed = false, online = true)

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
        val subagents = SubagentExpansion()
        fun chosen(open: Int?) = items(feed).chosen(open?.let(::id), subagents)
        assertEquals(id(3), chosen(3))
        assertNull(chosen(11))
        assertNull(chosen(null))
        // A closed subagent counts as its chat.
        assertEquals(id(2), chosen(20))
        subagents.toggle(id(2))
        assertEquals(id(20), chosen(20))
    }

    @Test fun `the keys go through the rows that show`() {
        val items = items(listOf(chat(1), chat(2, children = listOf(chat(20), chat(21)))) + (3..11).map { chat(it) })
        val subagents = SubagentExpansion()
        assertEquals((1..10).map(::id), items.chatIds(subagents))
        subagents.toggle(id(2))
        assertEquals((listOf(1, 2, 20, 21) + (3..10)).map(::id), items.chatIds(subagents))
    }

    @Test fun `a project without rows loads, fails or is empty`() {
        val loading = List(3) { ProjectChatItem.Loading(it) }
        assertEquals(loading, projectChatItems(null, failed = false, online = true))
        assertEquals(listOf(ProjectChatItem.Failed), projectChatItems(null, failed = true, online = true))
        assertEquals(listOf(ProjectChatItem.Failed), projectChatItems(null, failed = false, online = false))
        assertEquals(listOf(ProjectChatItem.Empty), items(emptyList()))
        // A failed refresh keeps the rows.
        assertEquals(listOf(ProjectChatItem.Chat(chat(1)), ProjectChatItem.Failed),
            projectChatItems(rows(listOf(chat(1))), failed = true, online = true))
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
