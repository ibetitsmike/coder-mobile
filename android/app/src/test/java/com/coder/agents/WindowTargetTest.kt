package com.coder.agents

import com.coder.agents.ui.HomeSection
import org.junit.Assert.*
import org.junit.Test

class WindowTargetTest {
    private val account = testAccount()

    @Test fun `a window opens what it was asked for and belongs to one account`() {
        val chat = WindowTarget.of(account, HomeSection.Agents, "chat")
        assertEquals(chat, WindowTarget.from(chat.segments))
        assertEquals("chat", chat.selection().chatId)
        val workspace = WindowTarget.of(account, HomeSection.Workspaces, "work")
        assertEquals("work", workspace.selection().workspaceId)
        assertNull(workspace.selection().chatId)
        assertEquals(HomeSection.Workspaces, workspace.selection().section)
        assertEquals(chat.account, workspace.account)
        assertFalse(account.host in chat.segments.joinToString("/"))
    }

    @Test fun `a target that names no page opens nothing`() {
        val key = account.windowKey
        for (segments in listOf(emptyList(), listOf(key), listOf(key, "Settings", "id"), listOf(key, "Agents", ".."), listOf(key, "Agents", "a", "b"))) {
            assertNull(WindowTarget.from(segments))
        }
    }
}
