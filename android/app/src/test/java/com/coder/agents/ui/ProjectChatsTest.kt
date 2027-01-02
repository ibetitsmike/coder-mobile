package com.coder.agents.ui

import com.coder.agents.chats.ChatFeed
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.io.IOException
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ProjectChatsTest {
    private val me = id(99)
    private fun id(number: Int) = UUID(0, number.toLong()).toString()
    private fun chat(number: Int, pin: Int? = null, owner: String = me, children: List<ChatSummary> = emptyList()) =
        ChatSummary(id(number), "Chat $number", ChatStatus.Waiting, Instant.EPOCH, ownerId = owner, pinOrder = pin, children = children)
    private fun items(feed: List<ChatSummary>?, more: Boolean = false, failed: Boolean = false, online: Boolean = true) =
        projectChatItems(feed, more, failed, online, me)
    private fun rows(vararg numbers: Int) = numbers.map { ProjectChatItem.Chat(chat(it)) }

    @Test fun `own pins come first in their order and the others stay as the server sent them`() {
        val feed = listOf(chat(1), chat(2, pin = 2), chat(3, pin = 1, owner = id(98)), chat(4, pin = 1), chat(5))
        assertEquals(listOf(4, 2, 1, 3, 5).map(::id), items(feed).chatIds(SubagentExpansion()))
    }

    @Test fun `the open chat has the fill only while its row shows`() {
        val feed = (1..11).map { chat(it, children = if (it == 2) listOf(chat(20)) else emptyList()) }
        val subagents = SubagentExpansion()
        fun chosen(open: Int?) = items(feed).chosen(open?.let(::id), subagents)
        assertEquals(id(3), chosen(3))
        assertNull(chosen(12))
        assertNull(chosen(null))
        // A closed subagent counts as its chat.
        assertEquals(id(2), chosen(20))
        subagents.toggle(id(2))
        assertEquals(id(20), chosen(20))
    }

    @Test fun `the keys go through the rows that show`() {
        val items = items(listOf(chat(1), chat(2, children = listOf(chat(20), chat(21)))) + (3..11).map { chat(it) })
        val subagents = SubagentExpansion()
        assertEquals((1..11).map(::id), items.chatIds(subagents))
        subagents.toggle(id(2))
        assertEquals((listOf(1, 2, 20, 21) + (3..11)).map(::id), items.chatIds(subagents))
    }

    @Test fun `a project loads, fails, is empty or has a next page`() {
        assertEquals(List(3) { ProjectChatItem.Loading(it) }, items(null))
        assertEquals(listOf(ProjectChatItem.Failed), items(null, failed = true))
        assertEquals(listOf(ProjectChatItem.Failed), items(null, online = false))
        assertEquals(listOf(ProjectChatItem.Empty), items(emptyList()))
        assertEquals(rows(1, 2), items(listOf(chat(1), chat(2))))
        assertEquals(rows(1) + ProjectChatItem.More, items(listOf(chat(1)), more = true))
        // A failed page keeps the rows, and Retry takes the place of the next one.
        assertEquals(rows(1) + ProjectChatItem.Failed, items(listOf(chat(1)), more = true, failed = true))
    }

    @Test fun `the list moves once for a chat that opened elsewhere, and never for a tap`() = runTest {
        var loaded = 0
        val feed = ChatFeed(ChatQuery()) { loaded++; ChatPage(listOf(chat(1), chat(2)), 2) }
        val run = launch { feed.run() }
        val expansion = ProjectExpansion()
        val shown = mutableListOf<Pair<String, Boolean>>()
        suspend fun find(number: Int) = expansion.find(id(number), feed) { shown += id(number) to it }
        find(1)
        assertEquals(listOf(id(1) to true), shown)
        // A refresh, or the user who scrolled away.
        find(1)
        assertEquals(1, shown.size)
        expansion.found(id(2))
        find(2)
        assertEquals(1, shown.size)
        // The list was away in the meantime.
        expansion.found(null)
        find(2)
        assertEquals(id(2) to false, shown.last())
        find(3)
        assertEquals(2, shown.size)
        // It was not there, and the list does not look again when it comes back.
        val loads = loaded
        expansion.found(null)
        find(3)
        assertEquals(loads, loaded)
        run.cancelAndJoin()
    }

    @Test fun `a search that failed starts again when the list comes back`() = runTest {
        for (failing in listOf(0, 50)) {
            var online = false
            val feed = ChatFeed(ChatQuery()) { offset ->
                if (!online && offset == failing) throw IOException()
                ChatPage((offset + 1..offset + 50).map { chat(it) }, 50)
            }
            val run = launch { feed.run() }
            val expansion = ProjectExpansion()
            var shown = 0
            expansion.find(id(70), feed) { shown++ }
            assertEquals(0, shown)
            // The same visit does not ask again and again.
            online = true
            expansion.find(id(70), feed) { shown++ }
            assertEquals(0, shown)
            expansion.found(null)
            expansion.find(id(70), feed) { shown++ }
            assertEquals(1, shown)
            run.cancelAndJoin()
        }
    }

    @Test fun `a project that closes ends the search for good`() = runTest {
        val feed = ChatFeed(ChatQuery()) { ChatPage(listOf(chat(1)), 1) }
        val expansion = ProjectExpansion()
        var shown = 0
        val search = launch { expansion.find(id(1), feed) { shown++ } }
        runCurrent()
        search.cancelAndJoin()
        val run = launch { feed.run() }
        runCurrent()
        expansion.find(id(1), feed) { shown++ }
        assertEquals(0, shown)
        run.cancelAndJoin()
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
