package com.coder.agents.ui

import androidx.compose.runtime.saveable.SaverScope
import com.coder.agents.automations.AutomationRef
import com.coder.agents.chats.ChatFilters
import com.coder.agents.chats.saved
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

    @Test fun `a build's new chat survives a restart and ends with the chat it created`() {
        val selection = ChatSelection().apply { creating = true; debugBuild = "build" }
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        val restored = ChatSelection.saver.restore(requireNotNull(saved))!!
        assertEquals("build", restored.debugBuild)
        restored.open("created")
        assertNull(restored.debugBuild)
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

    @Test fun `back from Projects reaches the chats only from the list itself`() {
        val selection = ChatSelection().apply { managingProjects = true }
        assertTrue(selection.backToChats)
        selection.projectPage = "page"
        assertFalse(selection.backToChats)
        selection.projectPage = null
        // A notification can open a chat while the list shows.
        selection.chatId = "chat"
        assertFalse(selection.backToChats)
        assertTrue(selection.showsChat)
    }

    @Test fun `managing projects leaves the open chat and returns to the chats`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces; open("chat"); projectPage = "page" }
        selection.manageProjects()
        assertEquals(null, selection.chatId)
        assertEquals(null, selection.projectPage)
        assertTrue(selection.managingProjects)
        assertTrue(selection.backToChats)
        selection.close()
        assertEquals(HomeSection.Agents, selection.section)
    }

    @Test fun `selection saves and restores every field across rotation`() {
        val selection = ChatSelection().apply {
            open("chat-1")
            filters = ChatFilters(unread = true)
            projectId = "p"
            managingProjects = true
            projectPage = "page"
            creatingProjectId = "page"
            automations = true
            feedback = true
            inbox = true
        }
        val scope = object : SaverScope { override fun canBeSaved(value: Any): Boolean = true }
        val saved = with(scope) { with(ChatSelection.saver) { save(selection) } }
        val restored = ChatSelection.saver.restore(saved!!)!!
        assertEquals(HomeSection.Agents, restored.section)
        assertEquals("chat-1", restored.chatId)
        assertEquals(ChatFilters(unread = true), restored.filters)
        assertEquals("p", restored.projectId)
        assertTrue(restored.managingProjects)
        assertEquals("page", restored.projectPage)
        assertEquals("page", restored.creatingProjectId)
        assertTrue(restored.automations)
        assertTrue(restored.feedback)
        assertTrue(restored.inbox)
        assertFalse(restored.creating)
    }

    @Test fun `a saved workspace return restores the hidden destination`() {
        val saved = listOf(ChatFilters.default.saved(), "", "chat-1", "false", "Workspaces", "true", "false", "", "")
        val restored = ChatSelection.saver.restore(saved)!!
        assertEquals(HomeSection.Workspaces, restored.section)
        assertFalse(restored.backToChats)
        restored.close()
        assertEquals(HomeSection.Workspaces, restored.section)
        assertTrue(restored.backToChats)
    }

    @Test fun `a chat opened from Settings returns there with the automation still open`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
            automation = ref
        }
        selection.open("chat-1")
        assertEquals(HomeSection.Agents, selection.section)
        selection.close()
        assertEquals(HomeSection.Settings, selection.section)
        assertEquals(ref, selection.automation)
        assertTrue(selection.automations)
    }

    @Test fun `automation selection saves and restores valid ids`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
            automation = ref
            open("chat-1")
        }
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        val restored = ChatSelection.saver.restore(requireNotNull(saved))!!
        assertEquals(ref, restored.automation)
        assertTrue(restored.automations)
        restored.close()
        assertEquals(HomeSection.Settings, restored.section)
    }

    @Test fun `invalid saved automation ids are not restored`() {
        val saved = listOf(ChatFilters.default.saved(), "", "", "false", "Settings", "Settings", "false", "", "", "", "", "true", "bad/org", "auto")
        val restored = ChatSelection.saver.restore(saved)!!
        assertNull(restored.automation)
    }

    @Test fun `the chat return and inbox are the last saver entries and older lists still restore`() {
        val selection = ChatSelection().apply {
            automationForm = "saved-form"
            automationChatId = "chat-1"
        }
        val scope = object : SaverScope { override fun canBeSaved(value: Any): Boolean = true }
        val saved = with(scope) { with(ChatSelection.saver) { save(selection) } }!! as List<*>
        val strings = saved.map { it as String }
        assertEquals("chat-1", strings[strings.lastIndex - 1])
        assertEquals("false", strings.last())
        val restored = ChatSelection.saver.restore(strings)!!
        assertEquals("saved-form", restored.automationForm)
        assertEquals("chat-1", restored.automationChatId)
        val older = ChatSelection.saver.restore(strings.dropLast(2))!!
        assertEquals("saved-form", older.automationForm)
        assertNull(older.automationChatId)
        assertNull(ChatSelection.saver.restore(strings.dropLast(3))!!.automationForm)
    }

    @Test fun `opening an automation from a chat backs back to that chat`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply { open("chat-1") }
        selection.openAutomation(ref)
        assertEquals(HomeSection.Settings, selection.section)
        assertEquals(ref, selection.automation)
        assertEquals("chat-1", selection.automationChatId)
        selection.backFromAutomation()
        assertEquals(HomeSection.Agents, selection.section)
        assertEquals("chat-1", selection.chatId)
        assertNull(selection.automation)
        assertFalse(selection.automations)
    }

    @Test fun `a restored chat automation backs back to the restored chat`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(ref)
        }
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        val restored = ChatSelection.saver.restore(requireNotNull(saved))!!
        assertEquals(ref, restored.automation)
        assertEquals("chat-1", restored.automationChatId)
        restored.backFromAutomation()
        assertEquals(HomeSection.Agents, restored.section)
        assertEquals("chat-1", restored.chatId)
        assertNull(restored.automationChatId)
    }

    @Test fun `a linked page and its open form restore together`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(ref)
            automationForm = "saved-form"
        }
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        val restored = ChatSelection.saver.restore(requireNotNull(saved))!!

        assertEquals(ref, restored.automation)
        assertEquals("chat-1", restored.automationChatId)
        assertEquals("saved-form", restored.automationForm)
        assertTrue(restored.automations)
        restored.backFromAutomation()
        assertEquals(HomeSection.Agents, restored.section)
        assertEquals("chat-1", restored.chatId)
    }

    @Test fun `back from a Settings automation returns to the automations list`() {
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
            automation = AutomationRef("org", "auto")
        }
        selection.backFromAutomation()
        assertEquals(HomeSection.Settings, selection.section)
        assertTrue(selection.automations)
        assertNull(selection.automation)
    }

    @Test fun `choosing Settings by hand clears a chat automation route`() {
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(AutomationRef("org", "auto"))
            automationForm = "saved-form"
            feedback = true
        }
        selection.showSettings()
        assertEquals(HomeSection.Settings, selection.section)
        assertFalse(selection.automations)
        assertNull(selection.automation)
        assertNull(selection.automationChatId)
        assertEquals("chat-1", selection.chatId)
        assertEquals("saved-form", selection.automationForm)
        assertTrue(selection.feedback)
    }

    @Test fun `choosing Settings keeps a Settings automation list, page and saved form`() {
        val ref = AutomationRef("org", "auto")
        for (page in listOf(null, ref)) {
            val selection = ChatSelection().apply {
                section = HomeSection.Settings
                automations = true
                automation = page
                automationForm = "saved-form"
                feedback = true
            }
            selection.showSettings()
            assertEquals(HomeSection.Settings, selection.section)
            assertTrue(selection.automations)
            assertEquals(page, selection.automation)
            assertNull(selection.automationChatId)
            assertEquals("saved-form", selection.automationForm)
            assertTrue(selection.feedback)
        }
    }

    @Test fun `back from Workspaces does not return to a chat automation`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(ref)
            section = HomeSection.Workspaces
        }
        selection.backFromSettings()
        assertEquals(HomeSection.Agents, selection.section)
        assertEquals("chat-1", selection.chatId)
        assertEquals(ref, selection.automation)
        assertTrue(selection.automations)
        assertEquals("chat-1", selection.automationChatId)
    }

}
