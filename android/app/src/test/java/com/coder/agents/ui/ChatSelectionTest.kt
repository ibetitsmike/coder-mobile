package com.coder.agents.ui

import org.junit.Assert.*
import org.junit.Test

class ChatSelectionTest {
    @Test fun `back from a workspace link returns there without keeping a hidden conversation`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.open("linked")
        assertEquals(HomeSection.Agents, selection.section)
        assertEquals("linked", selection.chatId)
        assertFalse(selection.backToChats)
        selection.close()
        assertEquals(HomeSection.Workspaces, selection.section)
        assertNull(selection.chatId)
        assertTrue(selection.backToChats)
    }

    @Test fun `replacing the chat in place clears the previous workspace return destination`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.open("linked")
        selection.open("another")
        assertTrue(selection.backToChats)
        selection.close()
        assertEquals(HomeSection.Agents, selection.section)
        assertNull(selection.chatId)
    }

    @Test fun `creating a chat while another chat is selected replaces it`() {
        val selection = ChatSelection().apply { chatId = "previous"; creating = true }
        assertFalse(selection.backToChats)
        selection.open("created")
        assertTrue(selection.backToChats)
        assertFalse(selection.creating)
        assertEquals("created", selection.chatId)
    }

    @Test fun `new chat above the list can return to it without a selected chat`() {
        val selection = ChatSelection()
        assertFalse(selection.backToChats)
        selection.creating = true
        assertTrue(selection.backToChats)
    }

    @Test fun `another tab hides the list target without losing the selected chat`() {
        val selection = ChatSelection().apply { open("chat") }
        assertTrue(selection.backToChats)
        selection.section = HomeSection.Workspaces
        assertFalse(selection.backToChats)
        selection.section = HomeSection.Settings
        assertFalse(selection.backToChats)
        selection.section = HomeSection.Agents
        assertTrue(selection.backToChats)
        assertEquals("chat", selection.chatId)
    }

    @Test fun `top level sections return to the list unless a form or chat is hidden`() {
        for (section in listOf(HomeSection.Workspaces, HomeSection.Settings)) {
            val selection = ChatSelection().apply { this.section = section }
            assertTrue(selection.backToChats)
            selection.creating = true
            assertFalse(selection.backToChats)
            selection.creating = false
            selection.chatId = "chat"
            assertFalse(selection.backToChats)
        }
    }
}
