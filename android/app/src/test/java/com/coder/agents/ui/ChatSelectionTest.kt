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
        selection.show(HomeTab.Projects)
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

    @Test fun `settings return entries follow chat return and inbox and older lists still restore`() {
        val selection = ChatSelection().apply {
            section = HomeSection.Workspaces
            openSettingsFromPanel()
            automationForm = "saved-form"
            automationChatId = "chat-1"
        }
        val scope = object : SaverScope { override fun canBeSaved(value: Any): Boolean = true }
        val saved = with(scope) { with(ChatSelection.saver) { save(selection) } }!! as List<*>
        val strings = saved.map { it as String }
        assertEquals("chat-1", strings[16])
        assertEquals("false", strings[17])
        assertEquals("Workspaces", strings[18])
        assertEquals("false", strings[19])
        val restored = ChatSelection.saver.restore(strings)!!
        assertEquals("saved-form", restored.automationForm)
        assertEquals("chat-1", restored.automationChatId)
        val older = ChatSelection.saver.restore(strings.take(16))!!
        assertEquals("saved-form", older.automationForm)
        assertNull(older.automationChatId)
        assertNull(ChatSelection.saver.restore(strings.take(15))!!.automationForm)
    }

    @Test fun `back from Settings returns to the page that opened the account panel`() {
        for (page in listOf(HomeSection.Agents, HomeSection.Workspaces, HomeSection.Settings)) {
            val selection = ChatSelection().apply {
                section = page
                automations = page == HomeSection.Settings
            }
            selection.openSettingsFromPanel()
            assertEquals(HomeSection.Settings, selection.section)
            assertFalse(selection.automations)
            selection.backFromSettings()
            assertEquals(page, selection.section)
            assertEquals(page == HomeSection.Settings, selection.automations)
        }
    }

    @Test fun `account panel Settings origin is cleared when Settings is left`() {
        val selection = ChatSelection().apply { openSettingsFromPanel() }
        assertTrue(selection.settingsFromPanel)
        selection.backFromSettings()
        assertFalse(selection.settingsFromPanel)

        selection.section = HomeSection.Workspaces
        selection.openSettingsFromPanel()
        assertTrue(selection.settingsFromPanel)
        selection.section = HomeSection.Agents
        assertFalse(selection.settingsFromPanel)

        val withoutPanel = ChatSelection().apply { section = HomeSection.Settings }
        assertFalse(withoutPanel.settingsFromPanel)
    }

    @Test fun `the account panel Settings back gesture follows the page that opened it`() {
        val chats = ChatSelection().apply { openSettingsFromPanel() }
        assertTrue(chats.backToChats)

        val workspaces = ChatSelection().apply {
            section = HomeSection.Workspaces
            openSettingsFromPanel()
        }
        assertFalse(workspaces.backToChats)

        val automations = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
            openSettingsFromPanel()
        }
        assertFalse(automations.backToChats)

        val projects = ChatSelection().apply {
            managingProjects = true
            openSettingsFromPanel()
        }
        assertFalse(projects.backToChats)
    }

    @Test fun `leaving Settings forgets the account panel return page`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.openSettingsFromPanel()
        selection.section = HomeSection.Agents
        selection.section = HomeSection.Settings
        selection.backFromSettings()
        assertEquals(HomeSection.Agents, selection.section)
    }

    @Test fun `opening the account panel twice keeps the first return page`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.openSettingsFromPanel()
        selection.openSettingsFromPanel()
        selection.backFromSettings()
        assertEquals(HomeSection.Workspaces, selection.section)
    }

    @Test fun `the account panel return from Automations survives saving and restoring`() {
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
        }
        selection.openSettingsFromPanel()
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        val restored = ChatSelection.saver.restore(requireNotNull(saved))!!
        assertEquals(HomeSection.Settings, restored.section)
        assertFalse(restored.automations)
        restored.backFromSettings()
        assertEquals(HomeSection.Settings, restored.section)
        assertTrue(restored.automations)
    }

    @Test fun `a saver list without the account panel return entries restores and backs to Agents`() {
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
        }
        selection.openSettingsFromPanel()
        val scope = object : SaverScope { override fun canBeSaved(value: Any): Boolean = true }
        val saved = with(scope) { with(ChatSelection.saver) { save(selection) } }!! as List<*>
        val strings = saved.map { it as String }
        val restored = ChatSelection.saver.restore(strings.take(18))!!
        assertEquals(HomeSection.Settings, restored.section)
        restored.backFromSettings()
        assertEquals(HomeSection.Agents, restored.section)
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

    @Test fun `showing Chats from a chat automation opens the chats page`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(ref)
        }
        selection.show(HomeTab.Chats)
        assertNull(selection.chatId)
        assertNull(selection.automationChatId)
        assertEquals(HomeTab.Chats, selection.tab)
        assertEquals(HomeSection.Agents, selection.section)
    }

    @Test fun `showing Workspaces from a chat automation does not restore the chat on Back`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(ref)
        }
        selection.show(HomeTab.Workspaces)
        selection.backFromSettings()
        assertNull(selection.chatId)
        assertEquals(HomeTab.Chats, selection.tab)
    }

    @Test fun `showing Chats closes a project New chat above Settings`() {
        val selection = ChatSelection().apply {
            creating = true
            creatingProjectId = "project"
            section = HomeSection.Settings
        }
        selection.show(HomeTab.Chats)
        assertFalse(selection.creating)
        assertNull(selection.creatingProjectId)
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

    @Test fun `home bar tab follows the visible page`() {
        val selection = ChatSelection()
        assertEquals(HomeTab.Chats, selection.tab)
        selection.managingProjects = true
        assertEquals(HomeTab.Projects, selection.tab)
        selection.section = HomeSection.Settings
        selection.automations = true
        assertEquals(HomeTab.Automate, selection.tab)
        selection.section = HomeSection.Workspaces
        assertEquals(HomeTab.Workspaces, selection.tab)
        selection.section = HomeSection.Settings
        selection.automations = false
        assertNull(selection.tab)
    }

    @Test fun `show projects leaves Workspaces`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.show(HomeTab.Projects)
        assertEquals(HomeSection.Agents, selection.section)
        assertTrue(selection.managingProjects)
        assertEquals(HomeTab.Projects, selection.tab)
    }

    @Test fun `show projects closes New chat`() {
        val selection = ChatSelection().apply { creating = true; chatId = "previous" }
        selection.show(HomeTab.Projects)
        assertFalse(selection.creating)
        assertNull(selection.chatId)
        assertTrue(selection.managingProjects)
    }

    @Test fun `show chats leaves Projects`() {
        val selection = ChatSelection().apply { managingProjects = true; projectPage = "page" }
        selection.show(HomeTab.Chats)
        assertEquals(HomeTab.Chats, selection.tab)
        assertFalse(selection.managingProjects)
        assertNull(selection.projectPage)
    }

    @Test fun `back after showing Workspaces from Projects returns to Chats`() {
        val selection = ChatSelection().apply { managingProjects = true }
        selection.show(HomeTab.Workspaces)
        assertEquals(HomeSection.Workspaces, selection.section)
        selection.backFromSettings()
        assertEquals(HomeSection.Agents, selection.section)
        assertFalse(selection.managingProjects)
        assertEquals(HomeTab.Chats, selection.tab)
    }

    @Test fun `show automate closes an open automation`() {
        val selection = ChatSelection().apply {
            section = HomeSection.Settings
            automations = true
            automation = AutomationRef("org", "auto")
            automationChatId = "chat"
        }
        selection.show(HomeTab.Automate)
        assertNull(selection.automation)
        assertNull(selection.automationChatId)
        assertTrue(selection.automations)
        assertEquals(HomeSection.Settings, selection.section)
        assertEquals(HomeTab.Automate, selection.tab)
    }

    @Test fun `show automate does not return to the account panel page`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces }
        selection.openSettingsFromPanel()
        selection.show(HomeTab.Automate)
        selection.backFromSettings()
        assertEquals(HomeSection.Agents, selection.section)
        assertEquals(HomeTab.Chats, selection.tab)
    }


    @Test fun `the rail keeps the chat beside the list for its place`() {
        for (tab in listOf(HomeTab.Workspaces, HomeTab.Automate)) {
            val selection = ChatSelection().apply { open("chat-1") }
            selection.switchTo(tab)
            assertEquals(tab, selection.tab)
            selection.switchTo(HomeTab.Chats)
            assertEquals(HomeTab.Chats, selection.tab)
            assertEquals("chat-1", selection.chatId)
        }
    }

    @Test fun `Chats and Projects of the rail each keep what is open`() {
        val selection = ChatSelection().apply { open(chat) }
        selection.switchTo(HomeTab.Projects)
        assertEquals(HomeTab.Projects, selection.tab)
        assertNull(selection.chatId)
        selection.openProject(project)
        selection.open(other)

        val scope = object : SaverScope { override fun canBeSaved(value: Any): Boolean = true }
        val saved = with(ChatSelection.saver) { scope.save(selection)!! }
        for (current in listOf(selection, ChatSelection.saver.restore(saved)!!)) {
            current.switchTo(HomeTab.Chats)
            assertEquals(HomeTab.Chats, current.tab)
            assertEquals(chat, current.chatId)
            assertNull(current.projectPage)
            current.switchTo(HomeTab.Workspaces)
            current.switchTo(HomeTab.Projects)
            assertEquals(other, current.chatId)
            assertEquals(project, current.projectPage)
        }
    }

    @Test fun `the shown place of the rail goes to its list and leaves the other one alone`() {
        val selection = ChatSelection().apply { open(chat) }
        selection.switchTo(HomeTab.Projects)
        selection.openProject(project)
        selection.open(other)
        selection.switchTo(HomeTab.Projects)
        assertEquals(HomeTab.Projects, selection.tab)
        assertNull(selection.chatId)
        assertNull(selection.projectPage)
        selection.switchTo(HomeTab.Chats)
        assertEquals(chat, selection.chatId)
    }

    @Test fun `a tab of the bar forgets what the rail kept`() {
        val selection = ChatSelection().apply { open(chat) }
        selection.switchTo(HomeTab.Projects)
        selection.show(HomeTab.Projects)
        selection.switchTo(HomeTab.Chats)
        assertNull(selection.chatId)
    }

    @Test fun `a row of Projects closes the chat over its page`() {
        val selection = ChatSelection().apply { switchTo(HomeTab.Projects) }
        selection.openProject(project)
        selection.open(chat)
        selection.openProject(project)
        assertNull(selection.chatId)
        assertEquals(project, selection.projectPage)
    }

    @Test fun `Automate of the rail keeps its page until it is chosen again`() {
        val selection = ChatSelection().apply { switchTo(HomeTab.Automate) }
        val ref = AutomationRef("org", "auto")
        selection.automation = ref
        selection.switchTo(HomeTab.Chats)
        selection.switchTo(HomeTab.Automate)
        assertEquals(ref, selection.automation)
        selection.switchTo(HomeTab.Automate)
        assertNull(selection.automation)
    }

    @Test fun `the rail opens the list of Automate`() {
        val selection = ChatSelection().apply {
            open("chat-1")
            openAutomation(AutomationRef("org", "auto"))
        }
        selection.switchTo(HomeTab.Automate)
        assertTrue(selection.automations)
        assertNull(selection.automation)
        assertNull(selection.automationChatId)
        selection.backFromSettings()
        assertEquals(HomeTab.Chats, selection.tab)
        assertEquals("chat-1", selection.chatId)
    }

    @Test fun `Back out of Projects in a wide window opens what Chats had`() {
        val selection = ChatSelection().apply { wide = true; open(chat) }
        selection.switchTo(HomeTab.Projects)
        // Back out of the list is a tap on Chats, and forgets the rest in a narrow window.
        selection.switchTo(HomeTab.Chats)
        assertEquals(chat, selection.chatId)
        selection.switchTo(HomeTab.Projects)
        assertNull(selection.chatId)
        selection.show(HomeTab.Chats)
        assertNull(selection.chatId)
        selection.switchTo(HomeTab.Projects)
        assertNull(selection.chatId)
    }

    @Test fun `a chat from elsewhere goes to Chats in a wide window and leaves Projects alone`() {
        val selection = ChatSelection().apply { wide = true; switchTo(HomeTab.Projects) }
        selection.openProject(project)
        selection.switchTo(HomeTab.Workspaces)
        selection.open(chat)
        assertEquals(HomeTab.Chats, selection.tab)
        assertEquals(chat, selection.chatId)
        assertNull(selection.projectPage)
        selection.close()
        assertEquals(HomeTab.Workspaces, selection.tab)
        selection.switchTo(HomeTab.Projects)
        assertEquals(project, selection.projectPage)
        assertNull(selection.chatId)
    }

    @Test fun `a chat of an automation returns to its page in a wide window`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply { wide = true; switchTo(HomeTab.Projects); openProject(project) }
        selection.switchTo(HomeTab.Automate)
        selection.automation = ref
        selection.open(chat)
        assertEquals(HomeTab.Chats, selection.tab)
        selection.close()
        assertEquals(HomeTab.Automate, selection.tab)
        assertEquals(ref, selection.automation)
    }

    @Test fun `a chat of a project stays beside the projects`() {
        val selection = ChatSelection().apply { wide = true; switchTo(HomeTab.Projects); openProject(project) }
        selection.open(chat, ofProject = true)
        assertEquals(HomeTab.Projects, selection.tab)
        selection.close()
        assertEquals(project, selection.projectPage)
    }

    @Test fun `a chat in a narrow window opens over Projects as before`() {
        val selection = ChatSelection().apply { show(HomeTab.Projects); openProject(project) }
        selection.open(chat)
        assertEquals(HomeTab.Projects, selection.tab)
        selection.close()
        assertEquals(project, selection.projectPage)
    }

    @Test fun `the list beside an automation from a chat ends the way back to that chat`() {
        val ref = AutomationRef("org", "auto")
        for (next in listOf(null, AutomationRef("org", "other"))) {
            val selection = ChatSelection().apply { open(chat); openAutomation(ref) }
            selection.leaveChatAutomation(ref)
            assertEquals(chat, selection.automationChatId)
            selection.leaveChatAutomation(next)
            assertNull(selection.automationChatId)
        }
    }

    private companion object {
        const val chat = "11111111-1111-4111-8111-111111111111"
        const val other = "22222222-2222-4222-8222-222222222222"
        const val project = "33333333-3333-4333-8333-333333333333"
    }
}
