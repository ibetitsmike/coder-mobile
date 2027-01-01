package com.coder.agents.ui

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class StartPageTest {
    @Test fun `the newest chats that wait for the user go first`() {
        val rows = listOf(
            chat("new", 9),
            chat("archived", 8, ChatStatus.RequiresAction).copy(archived = true),
            chat("foreign", 7, ChatStatus.RequiresAction).copy(ownerId = "other"),
            chat("old", 1, ChatStatus.RequiresAction),
            chat("asks", 2, ChatStatus.Running).copy(waitsForAnswer = true),
            chat("plan", 3).copy(waitsForAnswer = true),
        )
        assertEquals(StartChats(true, listOf(rows[5], rows[4])), startChats(rows, "me"))
    }

    @Test fun `without a waiting chat the newest two show`() {
        val rows = listOf(chat("a", 1), chat("b", 3, ChatStatus.Error), chat("c", 2))
        assertEquals(StartChats(false, listOf(rows[1], rows[2])), startChats(rows, "me"))
        assertEquals(StartChats(false, emptyList()), startChats(emptyList(), "me"))
    }

    @Test fun `the four workspaces used last show when they can be opened`() {
        val rows = listOf(workspace("never", null), workspace("a", 1), workspace("b", 5), workspace("locked", 9).copy(templateLoaded = false),
            workspace("c", 3), workspace("d", 4))
        assertEquals(listOf("b", "d", "c", "a"), recentlyUsed(rows).map { it.id })
    }

    private fun chat(title: String, at: Long, status: ChatStatus = ChatStatus.Waiting) =
        ChatSummary("00000000-0000-4000-8000-00000000000$at", title, status, Instant.ofEpochSecond(at), ownerId = "me")

    private fun workspace(id: String, used: Long?) = Workspace(id, id, "me", "me", "t", "Docker",
        WorkspaceBuild("b", BuildStatus.Running, "start", null, null), lastUsed = used?.let(Instant::ofEpochSecond))
}
