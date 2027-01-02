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

    @Test fun `an automation of a project backs to its page on a phone, also after a chat it started`() {
        val ref = AutomationRef("org", "auto")
        val selection = ChatSelection().apply { managingProjects = true; openProject("project"); openAutomation(ref) }
        for (back in listOf(ChatSelection::backFromAutomation, ChatSelection::backFromSettings)) {
            val again = restored(selection)
            again.open("chat-1")
            again.close()
            assertEquals(ref, again.automation)
            assertEquals(HomeSection.Settings, again.section)
            back(again)
            assertEquals(HomeSection.Agents, again.section)
            assertEquals("project", again.projectPage)
            assertNull(again.automation)
            assertEquals(HomeTab.Projects, again.tab)
        }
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


    private fun wide(change: ChatSelection.() -> Unit = {}) = ChatSelection().apply { fit(true); change() }

    private fun restored(selection: ChatSelection): ChatSelection {
        val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
        return ChatSelection.saver.restore(requireNotNull(saved))!!
    }

    @Test fun `a place changes the list and the right side stays`() {
        val selection = wide { open(chat) }
        for (tab in HomeTab.entries) {
            selection.switchTo(tab)
            selection.settle(page = false)
            assertEquals(tab, selection.place)
            assertEquals(HomeTab.Chats, selection.tab)
            assertEquals(chat, selection.chatId)
            assertTrue(selection.showsChat)
            assertEquals(tab, restored(selection).apply { fit(true) }.place)
        }
    }

    @Test fun `every page of the right side stays when the place changes`() {
        val automation = wide { take(HomeTab.Automate); this.automation = ref }
        automation.switchTo(HomeTab.Projects)
        automation.settle(page = false)
        assertEquals(HomeTab.Automate, automation.tab)
        assertEquals(ref, automation.automation)

        val workspace = wide { take(HomeTab.Workspaces) }
        workspace.switchTo(HomeTab.Chats)
        workspace.settle(page = true)
        assertEquals(HomeSection.Workspaces, workspace.section)
        assertEquals(HomeTab.Chats, workspace.place)

        val page = wide { take(HomeTab.Projects); openProject(project) }
        page.switchTo(HomeTab.Workspaces)
        page.settle(page = false)
        assertEquals(project, page.projectPage)

        val form = wide { create() }
        form.switchTo(HomeTab.Automate)
        form.settle(page = false)
        assertTrue(form.creating)
    }

    @Test fun `an empty right side follows the place`() {
        val selection = wide()
        for (tab in HomeTab.entries) {
            selection.switchTo(tab)
            selection.settle(page = false)
            assertEquals(tab, selection.tab)
            assertEquals(tab, selection.place)
            assertTrue(selection.isSettled(page = false))
        }
    }

    @Test fun `Back from a chat empties the right side and keeps the list`() {
        val selection = wide { open(chat); switchTo(HomeTab.Workspaces) }
        selection.close()
        assertFalse(selection.isSettled(page = false))
        selection.settle(page = false)
        assertEquals(HomeTab.Workspaces, selection.place)
        assertEquals(HomeTab.Workspaces, selection.tab)
        selection.backFromSettings()
        selection.settle(page = false)
        assertEquals(HomeTab.Chats, selection.place)
        assertEquals(HomeTab.Chats, selection.tab)
    }

    @Test fun `a row replaces the right side and Back does not return to it`() {
        val selection = wide { open(chat); switchTo(HomeTab.Projects) }
        selection.take(HomeTab.Projects)
        selection.openProject(project)
        assertNull(selection.chatId)
        selection.projectPage = null
        selection.settle(page = false)
        assertNull(selection.chatId)
        assertEquals(HomeTab.Projects, selection.place)
    }

    @Test fun `a tap on the shown place puts its list beside the page that has the whole room`() {
        for ((section, tab) in listOf(HomeSection.Workspaces to HomeTab.Workspaces, HomeSection.Settings to HomeTab.Automate)) {
            val terminal = Any()
            val selection = wide { take(tab) }
            selection.takeRoom(section, terminal)
            assertFalse(selection.listBeside)
            selection.switchTo(tab)
            selection.settle(page = true)
            // The screen composes again with the same page.
            selection.takeRoom(section, terminal)
            assertTrue(selection.listBeside)
            assertEquals(tab, selection.tab)
            assertEquals(tab, selection.place)
            // A page that opens new takes the whole room again, also after the other one closed.
            selection.takeRoom(section, Any())
            assertFalse(selection.listBeside)
        }
    }

    @Test fun `a page comes back beside the list after another place and a chat`() {
        val terminal = Any()
        val selection = wide { take(HomeTab.Workspaces) }
        selection.takeRoom(HomeSection.Workspaces, terminal)
        selection.switchTo(HomeTab.Chats)
        selection.settle(page = true)
        assertTrue(selection.listBeside)
        selection.take(HomeTab.Chats)
        selection.open(chat)
        selection.close()
        selection.settle(page = false)
        // The form of an automation has the room in between, which is another section.
        selection.takeRoom(HomeSection.Settings, Any())
        selection.switchTo(HomeTab.Workspaces)
        selection.settle(page = false)
        assertEquals(HomeTab.Workspaces, selection.tab)
        selection.takeRoom(HomeSection.Workspaces, terminal)
        assertTrue(selection.listBeside)
        // The row of the workspace opens it for itself.
        selection.take(HomeTab.Workspaces)
        assertFalse(selection.listBeside)
    }

    @Test fun `it is known where no list has the button of the closed rail`() {
        val selection = wide { take(HomeTab.Workspaces) }
        assertFalse(selection.withoutList)
        selection.takeRoom(HomeSection.Workspaces, Any())
        assertTrue(selection.withoutList)
        selection.switchTo(HomeTab.Workspaces)
        assertFalse(selection.withoutList)
        // A chat covers the page, and the list of chats shows.
        selection.take(HomeTab.Chats)
        assertFalse(selection.withoutList)
        selection.openSettingsFromPanel()
        assertTrue(selection.withoutList)
    }

    @Test fun `a page that closed and opens again takes the whole room`() {
        val form = Any()
        val selection = wide { take(HomeTab.Workspaces) }
        selection.takeRoom(HomeSection.Workspaces, form)
        selection.switchTo(HomeTab.Workspaces)
        selection.takeRoom(HomeSection.Workspaces, null)
        selection.takeRoom(HomeSection.Workspaces, form)
        assertFalse(selection.listBeside)
    }

    @Test fun `a restored window keeps the list beside the page, the hidden form and the search`() {
        val selection = wide { take(HomeTab.Workspaces); switchTo(HomeTab.Workspaces); projectSearch = "store"; searchesProjects = true }
        val again = restored(selection)
        again.fit(true)
        again.takeRoom(HomeSection.Workspaces, Any())
        assertTrue(again.listBeside)
        assertTrue(again.formHidden)
        assertEquals("store", again.projectSearch)
        assertTrue(again.searchesProjects)
        again.takeRoom(HomeSection.Workspaces, Any())
        assertFalse(again.listBeside)
    }

    @Test fun `a row replaces the automation for good`() {
        val selection = wide { take(HomeTab.Automate); automation = ref }
        selection.take(HomeTab.Workspaces)
        assertNull(selection.automation)
        selection.openForm(HomeSection.Settings)
        selection.settle(page = false)
        assertEquals(HomeTab.Workspaces, selection.tab)
    }

    @Test fun `a chat of a project returns to its page`() {
        val selection = wide { take(HomeTab.Projects); openProject(project) }
        selection.open(chat, ofProject = true)
        selection.switchTo(HomeTab.Workspaces)
        selection.close()
        selection.settle(page = false)
        assertEquals(project, selection.projectPage)
        assertEquals(HomeTab.Workspaces, selection.place)
    }

    @Test fun `a chat from elsewhere leaves the list and does not return to the project`() {
        val selection = wide { take(HomeTab.Projects); openProject(project) }
        selection.open(chat)
        assertEquals(HomeTab.Projects, selection.place)
        assertEquals(HomeTab.Chats, selection.tab)
        selection.close()
        selection.settle(page = false)
        assertNull(selection.projectPage)
        assertEquals(HomeTab.Projects, selection.place)
    }

    @Test fun `the project of a chat returns to the chat`() {
        val selection = wide { open(chat); switchTo(HomeTab.Workspaces); openProjectOfChat(project) }
        assertEquals(project, selection.projectPage)
        assertNull(selection.chatId)
        assertEquals(listOf(chat), selection.chatsBelow)
        assertTrue(selection.covers)
        assertEquals(HomeTab.Workspaces, selection.place)
        for (current in listOf(restored(selection).apply { fit(true) }, selection)) {
            current.settle(page = false)
            current.closeProject()
            assertEquals(chat, current.chatId)
            assertEquals(chat, current.returned)
            assertTrue(current.chatsBelow.isEmpty())
            assertNull(current.projectPage)
            assertEquals(HomeTab.Chats, current.tab)
            assertEquals(HomeTab.Workspaces, current.place)
        }
    }

    @Test fun `a chat below the page of its project keeps where it was opened from`() {
        val page = wide { take(HomeTab.Projects); openProject(project); open(chat, ofProject = true); openProjectOfChat(project) }
        page.closeProject()
        assertEquals(chat, page.chatId)
        page.close()
        assertEquals(project, page.projectPage)
        page.closeProject()
        assertNull(page.projectPage)
        assertNull(page.chatId)

        val workspace = wide { take(HomeTab.Workspaces); open(chat); openProjectOfChat(project) }
        assertTrue(workspace.returnsToWorkspaces)
        workspace.closeProject()
        workspace.close()
        assertEquals(HomeSection.Workspaces, workspace.section)
    }

    @Test fun `another chat of the project leads back through its page to the first chat`() {
        val selection = wide { open(chat); openProjectOfChat(project); open(other, ofProject = true) }
        selection.close()
        assertEquals(project, selection.projectPage)
        selection.closeProject()
        assertEquals(chat, selection.chatId)
    }

    @Test fun `a row forgets the chat below a project`() {
        for (tab in HomeTab.entries) {
            val selection = wide { open(chat); openProjectOfChat(project); take(tab) }
            assertTrue(selection.chatsBelow.isEmpty())
            selection.closeProject()
            assertNull(selection.chatId)
        }
        val elsewhere = wide { open(chat); openProjectOfChat(project); open(other) }
        assertTrue(elsewhere.chatsBelow.isEmpty())
    }

    @Test fun `Back goes on when the chat below is gone`() {
        val selection = wide { open(chat); switchTo(HomeTab.Projects); openProjectOfChat(project); closeProject() }
        selection.leaveReturned()
        selection.settle(page = false)
        assertNull(selection.chatId)
        assertEquals(HomeTab.Projects, selection.place)
        assertEquals(HomeTab.Projects, selection.tab)
        // Only the chat that Back led to is left this way.
        val open = wide { open(chat) }
        open.leaveReturned()
        assertEquals(chat, open.chatId)
    }

    @Test fun `a fold and an unfold keep the chat below a project`() {
        for (tab in HomeTab.entries) {
            val folded = wide { open(chat); switchTo(tab); openProjectOfChat(project); fit(false) }
            assertEquals(project, folded.projectPage)
            folded.closeProject()
            assertEquals(chat, folded.chatId)
            folded.close()
            assertEquals(tab, folded.tab)

            val unfolded = wide { open(chat); switchTo(tab); openProjectOfChat(project); fit(false); fit(true) }
            assertEquals(HomeTab.Projects, unfolded.place)
            unfolded.closeProject()
            assertEquals(chat, unfolded.chatId)
        }
    }

    @Test fun `the workspace and the automation of a chat return to the chat`() {
        val workspace = wide { open(chat); workspaceId = "workspace"; section = HomeSection.Workspaces }
        assertEquals(HomeTab.Chats, workspace.place)
        assertTrue(workspace.isSettled(page = false))
        workspace.workspaceId = null
        assertTrue(workspace.isSettled(page = true))
        workspace.settle(page = false)
        assertTrue(workspace.showsChat)
        assertEquals(chat, workspace.chatId)

        val automation = wide { open(chat); openAutomation(ref) }
        assertEquals(HomeTab.Chats, automation.place)
        automation.backFromAutomation()
        assertEquals(chat, automation.chatId)
        assertTrue(automation.isSettled(page = false))
    }

    @Test fun `a chat of a workspace or an automation returns to its page`() {
        val workspace = wide { take(HomeTab.Workspaces); open(chat) }
        assertEquals(HomeTab.Workspaces, workspace.place)
        assertTrue(workspace.returnsToWorkspaces)
        workspace.close()
        assertEquals(HomeSection.Workspaces, workspace.section)

        val automation = wide { take(HomeTab.Automate); this.automation = ref; open(chat) }
        automation.close()
        assertEquals(HomeTab.Automate, automation.tab)
        assertEquals(ref, automation.automation)
    }

    @Test fun `a form returns to what the right side had`() {
        val chatBelow = wide { open(chat); switchTo(HomeTab.Workspaces); openForm(HomeSection.Workspaces) }
        assertTrue(chatBelow.isSettled(page = true))
        chatBelow.settle(page = false)
        assertEquals(chat, chatBelow.chatId)
        assertTrue(chatBelow.showsChat)
        assertEquals(HomeTab.Workspaces, chatBelow.place)

        val automationBelow = wide { take(HomeTab.Automate); this.automation = ref; openForm(HomeSection.Workspaces) }
        automationBelow.settle(page = false)
        assertEquals(HomeTab.Automate, automationBelow.tab)
        assertEquals(ref, automationBelow.automation)

        val projectBelow = wide { take(HomeTab.Projects); openProject(project); openForm(HomeSection.Settings) }
        projectBelow.settle(page = false)
        assertEquals(project, projectBelow.projectPage)
        assertEquals(HomeSection.Agents, projectBelow.section)
    }

    @Test fun `a form over a page that covers a chat returns to the page, then to the chat`() {
        val overWorkspace = wide { open(chat); section = HomeSection.Workspaces; switchTo(HomeTab.Automate); openForm(HomeSection.Settings) }
        for (selection in listOf(restored(overWorkspace).apply { fit(true) }, overWorkspace)) {
            assertTrue(selection.isSettled(page = true))
            selection.settle(page = false)
            assertEquals(HomeSection.Workspaces, selection.section)
            assertEquals(HomeTab.Automate, selection.place)
            assertTrue(selection.isSettled(page = true))
            selection.settle(page = false)
            assertEquals(chat, selection.chatId)
            assertTrue(selection.showsChat)
        }

        val overAutomation = wide { open(chat); openAutomation(ref); openForm(HomeSection.Workspaces) }
        overAutomation.settle(page = false)
        assertEquals(HomeTab.Automate, overAutomation.tab)
        assertEquals(ref, overAutomation.automation)
        overAutomation.backFromAutomation()
        overAutomation.settle(page = false)
        assertTrue(overAutomation.showsChat)
    }

    /** The right side of a wide window with the pages that other classes hold, as AgentsHome joins them. */
    private inner class RightSide {
        var selection = wide()
        private var workspace = false
        private var workspaceForm = false
        private var automationForm = false

        val shown get() = when (selection.section) {
            HomeSection.Agents -> when {
                selection.creating -> "new chat"
                selection.chatId == other -> "other chat"
                selection.chatId != null -> "chat"
                selection.projectPage != null -> if (selection.chatsBelow.isEmpty()) "project" else "its project"
                else -> "empty"
            }
            HomeSection.Workspaces -> if (workspaceForm) "new workspace" else if (workspace) "workspace" else "empty"
            HomeSection.Settings -> when {
                !selection.automations -> "settings"
                automationForm && !selection.formHidden -> "new automation"
                selection.automation != null -> "automation"
                else -> "empty"
            }
        }
        private val page get() = when (selection.section) {
            HomeSection.Agents -> false
            HomeSection.Workspaces -> workspaceForm || workspace && !selection.formOpen
            HomeSection.Settings -> automationForm && !selection.formHidden
        }

        fun settle() {
            repeat(6) {
                selection.settle(page)
                if (selection.section == HomeSection.Agents && !selection.returnsToWorkspaces) workspace = false
            }
            assertTrue(selection.isSettled(page))
        }

        fun open(next: String) {
            when (next) {
                "project" -> { selection.take(HomeTab.Projects); workspace = false; selection.openProject(project) }
                "chat" -> selection.open(chat, ofProject = shown == "project")
                "its project" -> selection.openProjectOfChat(project)
                "other chat" -> selection.open(other, ofProject = true)
                "workspace" -> {
                    if (shown == "empty") selection.take(HomeTab.Workspaces)
                    selection.section = HomeSection.Workspaces
                    workspace = true
                }
                "automation" -> if (shown == "empty") { selection.take(HomeTab.Automate); selection.automation = ref } else selection.openAutomation(ref)
                "new chat" -> selection.create()
                "new workspace" -> { selection.openForm(HomeSection.Workspaces); workspaceForm = true }
                "new automation" -> { selection.openForm(HomeSection.Settings); automationForm = true }
            }
            settle()
            assertEquals(next, shown)
        }

        /** The open form made what it is for. */
        fun made() {
            if (workspaceForm) workspace = true else selection.automation = AutomationRef("org", "made")
            workspaceForm = false
            automationForm = false
            selection.formMade()
            settle()
        }

        fun back() {
            when (shown) {
                "new chat" -> selection.stopCreating()
                "chat", "other chat" -> selection.close()
                "project", "its project" -> selection.closeProject()
                "workspace" -> workspace = false
                "new workspace" -> workspaceForm = false
                "automation" -> selection.backFromAutomation()
                "new automation" -> automationForm = false
            }
            settle()
        }
    }

    /** What each page of the right side leads to without a row of a list. Forms open from every page through the rail. */
    private val leadsTo = listOf("new chat", "new workspace", "new automation").let { forms ->
        mapOf(
            "project" to forms + "chat" + "automation", "chat" to forms + "workspace" + "automation" + "its project", "workspace" to forms + "chat",
            "its project" to forms + "other chat", "other chat" to forms + "workspace" + "automation",
            "automation" to forms + "chat", "new chat" to forms, "new workspace" to forms, "new automation" to forms,
        )
    }

    private fun paths(path: List<String>): List<List<String>> = listOf(path) + leadsTo.getValue(path.last())
        .filter { next -> next !in path }
        .flatMap { paths(path + it) }

    @Test fun `Back leads through every page that was open, in order`() {
        val interruptions = mapOf<String, RightSide.() -> Unit>(
            "nothing" to {},
            "a rotation" to { selection = restored(selection).apply { fit(true) } },
            "folding and unfolding" to { selection.fit(false); selection.fit(true) },
            "Settings" to { selection.openSettingsFromPanel(); settle(); selection.backFromSettings() },
            "a rotation in Settings" to {
                selection.openSettingsFromPanel()
                settle()
                selection = restored(selection).apply { fit(true) }
                assertEquals("settings", shown)
                selection.backFromSettings()
            },
            "another place" to { selection.switchTo(HomeTab.Projects) },
        )
        val all = listOf("project", "chat", "workspace", "automation").flatMap { paths(listOf(it)) }
        assertTrue(all.size > 100)
        val wrong = mutableListOf<String>()
        for ((name, interrupt) in interruptions) for (path in all) {
            val right = RightSide()
            path.forEach(right::open)
            right.interrupt()
            right.settle()
            val seen = mutableListOf(right.shown)
            repeat(path.size) { right.back(); seen += right.shown }
            val want = path.reversed() + "empty"
            if (seen != want) wrong += "$name: $path gave $seen"
        }
        assertTrue("${wrong.size} of ${all.size * interruptions.size}\n" + wrong.take(40).joinToString("\n"), wrong.isEmpty())
    }

    @Test fun `what a form made leads back to what the form covered`() {
        val right = RightSide().apply { listOf("workspace", "chat", "new workspace").forEach(::open); made() }
        assertEquals("workspace", right.shown)
        right.back()
        assertEquals("chat", right.shown)

        val automation = RightSide().apply { listOf("automation", "chat", "new automation").forEach(::open); made() }
        assertEquals("automation", automation.shown)
        automation.back()
        assertEquals("chat", automation.shown)
    }

    @Test fun `another automation of a chat that came from one leads back to the list of Automations`() {
        val right = RightSide().apply { listOf("automation", "chat").forEach(::open); selection.openAutomation(AutomationRef("org", "second")) }
        right.back()
        assertEquals("chat", right.shown)
        right.back()
        assertEquals("empty", right.shown)
        assertEquals(HomeTab.Automate, right.selection.tab)
    }

    @Test fun `a chat that is opened again is not below itself`() {
        val selection = wide { open(chat); openProjectOfChat(project); open(chat, ofProject = true); openProjectOfChat(project) }
        assertEquals(listOf(chat), selection.chatsBelow)
        selection.open(other, ofProject = true)
        selection.openProjectOfChat(project)
        assertEquals(listOf(other, chat), restored(selection).chatsBelow)
    }

    @Test fun `a fold keeps the page below New chat`() {
        val right = RightSide().apply { listOf("workspace", "new chat").forEach(::open); selection.fit(false) }
        right.selection.stopCreating()
        assertEquals("workspace", right.shown)
    }

    @Test fun `New chat over a form that covered it comes back to the form`() {
        val right = RightSide().apply { listOf("new chat", "new workspace").forEach(::open) }
        right.open("new chat")
        right.back()
        assertEquals("new workspace", right.shown)
        right.back()
        assertEquals("empty", right.shown)
    }

    @Test fun `New chat over two forms that covered it comes back to both`() {
        val right = RightSide().apply { listOf("new chat", "new workspace", "new automation", "new chat").forEach(::open) }
        right.back()
        assertEquals("new automation", right.shown)
        right.back()
        assertEquals("new workspace", right.shown)
        right.back()
        assertEquals("empty", right.shown)
    }

    @Test fun `a row chosen after a form closed on the folded phone stays when it unfolds`() {
        for ((form, row) in listOf("new workspace" to "workspace", "new automation" to "automation")) {
            val right = RightSide().apply { listOf("chat", form).forEach(::open) }
            right.selection.fit(false)
            right.settle()
            assertEquals(form, right.shown)
            right.back()
            right.open(row)
            right.selection.fit(true)
            right.settle()
            assertEquals(row, right.shown)
            right.back()
            assertEquals("chat", right.shown)
        }
    }

    @Test fun `a deleted project is not below the chats that it led to`() {
        val selection = wide { take(HomeTab.Projects); openProject(project); open(chat, ofProject = true); openProjectOfChat(project) }
        selection.projectDeleted(project)
        assertEquals(chat, selection.chatId)
        selection.close()
        assertNull(selection.projectPage)
        assertTrue(selection.chatsBelow.isEmpty())
    }

    @Test fun `a rotation keeps Settings over an automation`() {
        for (wide in listOf(true, false)) {
            val selection = ChatSelection().apply { fit(wide); openAutomation(ref); openSettingsFromPanel() }
            val again = restored(selection).apply { fit(wide) }
            assertEquals(HomeSection.Settings, again.section)
            assertFalse(again.automations)
            again.backFromSettings()
            assertTrue(again.automations)
            assertEquals(ref, again.automation)
        }
    }

    @Test fun `Settings below a form or a chat gives way to the page below it`() {
        val wrong = mutableListOf<String>()
        var count = 0
        for (path in listOf("project", "chat", "workspace", "automation").flatMap { paths(listOf(it)) }) for (at in 1 until path.size) {
            if (path[at] in listOf("workspace", "automation", "its project", "other chat")) continue // Only the page itself links to these.
            count++
            val right = RightSide()
            path.take(at).forEach(right::open)
            right.selection.openSettingsFromPanel()
            right.settle()
            assertEquals("settings", right.shown)
            path.drop(at).forEach(right::open)
            val seen = mutableListOf(right.shown)
            repeat(path.size) { right.back(); seen += right.shown }
            // A chat from elsewhere does not lead to the project, except through an automation of it.
            val want = (if (path[at] == "chat" && path[at - 1] != "automation") path - "project" else path).reversed() + "empty"
            if (seen.take(want.size) != want) wrong += "$path, Settings before ${path[at]}: $seen"
        }
        assertTrue(count > 200)
        assertTrue("${wrong.size} of $count\n" + wrong.take(30).joinToString("\n"), wrong.isEmpty())
    }

    @Test fun `a phone returns from a chat to Settings as before`() {
        val selection = ChatSelection().apply { section = HomeSection.Workspaces; openSettingsFromPanel(); open(chat) }
        selection.close()
        assertEquals(HomeSection.Settings, selection.section)
        assertFalse(selection.automations)
    }

    @Test fun `a form that a chat replaced does not lead back to its origin`() {
        val selection = wide { open(chat); section = HomeSection.Workspaces; openForm(HomeSection.Settings); take(HomeTab.Chats); open(chat) }
        selection.close()
        selection.settle(page = false)
        assertEquals(HomeSection.Agents, selection.section)
    }

    @Test fun `New chat returns to what the right side had`() {
        val workspace = wide { take(HomeTab.Workspaces); create() }
        assertEquals(HomeTab.Workspaces, workspace.place)
        workspace.stopCreating()
        assertEquals(HomeSection.Workspaces, workspace.section)
        assertTrue(workspace.isSettled(page = true))

        val above = wide { open(chat); create(); stopCreating() }
        assertEquals(chat, above.chatId)
        assertTrue(above.showsChat)
    }

    @Test fun `Settings has no place and leaves both sides as they were`() {
        val selection = wide { open(chat); switchTo(HomeTab.Projects); openSettingsFromPanel() }
        assertNull(selection.place)
        assertTrue(selection.isSettled(page = false))
        selection.backFromSettings()
        assertEquals(HomeTab.Projects, selection.place)
        assertEquals(chat, selection.chatId)

        selection.openSettingsFromPanel()
        selection.switchTo(HomeTab.Workspaces)
        selection.settle(page = false)
        assertEquals(HomeTab.Workspaces, selection.place)
        assertTrue(selection.showsChat)
        assertEquals(chat, selection.chatId)
    }

    @Test fun `a fold keeps the chat and Back leads to the list that was beside it`() {
        for (tab in HomeTab.entries) {
            val selection = wide { open(chat); switchTo(tab); fit(false) }
            assertTrue(selection.showsChat)
            assertEquals(chat, selection.chatId)
            selection.close()
            assertEquals(tab, selection.tab)
            assertEquals(tab, selection.place)
        }
    }

    @Test fun `a fold keeps a page with its own place`() {
        val page = wide { take(HomeTab.Projects); openProject(project); switchTo(HomeTab.Chats); fit(false) }
        assertEquals(project, page.projectPage)
        assertEquals(HomeTab.Projects, page.tab)
        val automation = wide { take(HomeTab.Automate); this.automation = ref; switchTo(HomeTab.Chats); fit(false) }
        assertEquals(HomeTab.Automate, automation.tab)
        assertEquals(ref, automation.automation)
    }

    @Test fun `an unfold shows the list of what is open`() {
        for (tab in HomeTab.entries) {
            assertEquals(tab, ChatSelection().apply { show(tab); fit(true) }.place)
        }
        val linked = ChatSelection().apply { show(HomeTab.Workspaces); open(chat); fit(true) }
        assertEquals(HomeTab.Workspaces, linked.place)
        assertEquals(chat, linked.chatId)
    }

    @Test fun `a row hides an unfinished form until the form is opened again`() {
        val selection = wide { take(HomeTab.Automate); openForm(HomeSection.Settings) }
        assertFalse(selection.formHidden)
        selection.take(HomeTab.Chats)
        assertTrue(selection.formHidden)
        selection.openForm(HomeSection.Settings)
        assertFalse(selection.formHidden)
        selection.take(HomeTab.Chats)
        // The phone layout shows it as before.
        selection.fit(false)
        assertFalse(selection.formHidden)
    }

    @Test fun `a page that took the whole room gets the list of another place beside it`() {
        val selection = wide { openForm(HomeSection.Workspaces) }
        assertFalse(selection.listBeside)
        selection.switchTo(HomeTab.Chats)
        assertTrue(selection.listBeside)
        selection.take(HomeTab.Chats)
        assertFalse(selection.listBeside)
    }

    @Test fun `a narrow window has no list of its own`() {
        val selection = ChatSelection().apply { open(chat) }
        selection.take(HomeTab.Projects)
        assertEquals(chat, selection.chatId)
        selection.close()
        assertTrue(selection.isSettled(page = false))
    }

    @Test fun `a chat in a narrow window opens over Projects as before`() {
        val selection = ChatSelection().apply { show(HomeTab.Projects); openProject(project) }
        selection.open(chat)
        assertEquals(HomeTab.Projects, selection.tab)
        selection.close()
        assertEquals(project, selection.projectPage)
    }

    private companion object {
        val ref = AutomationRef("org", "auto")
        const val chat = "11111111-1111-4111-8111-111111111111"
        const val other = "22222222-2222-4222-8222-222222222222"
        const val project = "33333333-3333-4333-8333-333333333333"
    }

    @Test fun `a workspace lies over the chat that Back leads to`() {
        val selection = ChatSelection().apply { fit(wide = true) }
        selection.section = HomeSection.Workspaces
        assertFalse(selection.workspaceOverChat)
        selection.show(HomeTab.Chats)
        selection.open("chat")
        assertFalse(selection.workspaceOverChat)
        selection.section = HomeSection.Workspaces
        assertTrue(selection.workspaceOverChat)
        selection.settle(page = false)
        assertTrue(selection.showsChat)
        // The form of a new workspace leaves by its own Back, its page leads to the chat again.
        selection.openForm(HomeSection.Workspaces)
        assertFalse(selection.workspaceOverChat)
        selection.formMade()
        assertTrue(selection.workspaceOverChat)
        // New chat lies over the chat.
        selection.settle(page = false)
        selection.create()
        selection.section = HomeSection.Workspaces
        assertFalse(selection.workspaceOverChat)
    }
}
