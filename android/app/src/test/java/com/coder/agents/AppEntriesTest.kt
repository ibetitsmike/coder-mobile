package com.coder.agents

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.named
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.HomeSection
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class AppEntriesTest {
    private val entries = AppEntries()
    private val selection = ChatSelection()

    @Test fun `new chat opens once after account setup without discarding previous selection`() {
        selection.open("previous")
        selection.section = HomeSection.Settings
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.receive("android.intent.action.MAIN")
        assertFalse(selection.creating)
        entries.open(selection)
        assertEquals(HomeSection.Agents, selection.section)
        assertTrue(selection.creating)
        assertEquals("previous", selection.chatId)
        selection.creating = false
        entries.open(selection)
        assertFalse(selection.creating)
    }

    @Test fun `the voice tile opens a new chat`() {
        selection.section = HomeSection.Settings
        entries.receive("com.coder.agents.VOICE")
        assertEquals(Shortcut.Voice, entries.pending)
        entries.open(selection)
        assertEquals(HomeSection.Agents, selection.section)
        assertTrue(selection.creating)
        assertNull(entries.pending)
    }

    @Test fun `a chat named by an assistant opens once found, and otherwise shows the search`() {
        val target = NamedChat.from("com.coder.agents.OPEN_NAMED_CHAT", " Fork maintainer ")!!
        assertEquals("Fork maintainer", target.name)
        assertNull(NamedChat.from("com.coder.agents.OPEN_NAMED_CHAT", " "))
        assertNull(NamedChat.from("android.intent.action.VIEW", "Fork maintainer"))
        selection.section = HomeSection.Settings
        entries.receive(target)
        entries.open(selection)
        assertEquals("Fork maintainer", selection.requestedSearch)
        assertNull(selection.chatId)
        selection.requestedSearch = null
        entries.receive(target)
        entries.open(selection, "chat")
        assertEquals("chat", selection.chatId)
        assertNull(selection.requestedSearch)
    }

    @Test fun `a name means one chat, by its whole title before a part of it`() {
        fun chat(id: String, title: String) = ChatSummary(id, title, ChatStatus.Waiting, Instant.EPOCH)
        val rows = listOf(chat("1", "Fork maintainer"), chat("2", "Fork maintainer notes"), chat("3", "Release"))
        assertEquals("1", rows.named("fork MAINTAINER ")?.id)
        assertEquals("3", rows.named("rele")?.id)
        assertNull(rows.named("fork"))
        assertNull(rows.named("missing"))
        assertNull((rows + chat("4", "Release")).named("release"))
    }

    @Test fun `latest valid destination wins and sign out drops pending navigation`() {
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.receive("com.coder.agents.WORKSPACES")
        entries.open(selection)
        assertEquals(HomeSection.Workspaces, selection.section)
        assertFalse(selection.creating)
        entries.receive("com.coder.agents.NEW_CHAT")
        entries.clear()
        entries.open(selection)
        assertEquals(HomeSection.Workspaces, selection.section)
        assertNull(entries.pending)
    }

    @Test fun `external chat actions must resolve to a current account row before navigation`() {
        val key = "a".repeat(64)
        val action = "com.coder.agents.OPEN.$key"
        selection.section = HomeSection.Workspaces
        entries.receive(action)
        assertEquals(key, (entries.pending as ChatRoute).key)
        entries.open(selection)
        assertNull(selection.chatId)
        assertEquals(HomeSection.Workspaces, selection.section)
        entries.receive(action)
        entries.open(selection, "chat-1")
        assertEquals("chat-1", selection.chatId)
        assertEquals(HomeSection.Agents, selection.section)
        assertNull(entries.pending)
    }

    @Test fun `alert routes are opaque navigation keys and do not accept broadcast actions`() {
        val key = "00000000-0000-4000-8000-000000000001"
        entries.receive(AlertRoute.prefix + key + ":stop")
        assertNull(entries.pending)
        entries.receive(AlertRoute.prefix + "chat-1")
        assertNull(entries.pending)
        entries.receive(AlertRoute.prefix + key)
        assertEquals(key, (entries.pending as AlertRoute).key)
        entries.open(selection)
        assertNull(selection.chatId)
        entries.receive(AlertRoute.prefix + key)
        entries.open(selection, "owned-chat")
        assertEquals("owned-chat", selection.chatId)
        assertNull(entries.pending)
    }

    @Test fun `unrecognized actions never open a destination`() {
        for (action in listOf(null, "", "NEW_CHAT", "com.coder.agents.OPEN.chat-1", "com.coder.agents.WORKSPACES ")) {
            entries.receive(action)
            assertNull(entries.pending)
        }
    }
}
