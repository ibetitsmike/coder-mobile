package com.coder.agents.chats

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class ProjectScopeTest {
    private val projects = listOf("a", "b", "c", "d", "e").map { ChatProject(it, "Project $it") }

    private fun chat(project: String?, unread: Boolean = false, status: ChatStatus = ChatStatus.Waiting) =
        ChatSummary("chat-$project", "Chat", status, Instant.EPOCH, unread, projectId = project, ownerId = "me")

    @Test fun `the scope and the last projects outlive a restart`() {
        val disk = mutableMapOf<String, String?>()
        val save = { key: String, value: String? -> disk[key] = value }
        val store = ProjectScopeStore(disk::get, save)
        assertNull(store.id)
        for (id in listOf("a", "b", "a")) store.choose(id, "Project $id")
        val restarted = ProjectScopeStore(disk::get, save)
        assertEquals("a" to "Project a", restarted.id to restarted.name)
        assertEquals(listOf("a", "b"), restarted.recent)
        restarted.choose("a", null)
        assertEquals("the projects have not loaded", "Project a", restarted.name)
        restarted.choose("b", null)
        assertNull("never another project's name", restarted.name)
        restarted.choose(null, null)
        assertNull(ProjectScopeStore(disk::get, save).id)
        assertEquals(listOf("b", "a"), ProjectScopeStore(disk::get, save).recent)
    }

    @Test fun `a short menu keeps the pinned, the open and the last chosen projects`() {
        val summaries = listOf(ProjectSummary("e", pinned = true, pinOrder = 2), ProjectSummary("d", pinned = true, pinOrder = 1), ProjectSummary("a"))
        fun menu(id: String?, capacity: Int, recent: List<String> = emptyList()) =
            ProjectScope(projects, id, recent = recent, summaries = summaries).menu(capacity).joinToString("") { it.id }
        assertEquals("deabc", menu(null, 5))
        assertEquals("dea", menu(null, 4))
        assertEquals("dec", menu("c", 4))
        assertEquals("deb", menu(null, 4, recent = listOf("gone", "b")))
        assertEquals("deabc", menu("c", Int.MAX_VALUE))
    }

    @Test fun `marks come from the summaries and without them from the loaded chats`() {
        val chats = listOf(chat("a", unread = true), chat("b", status = ChatStatus.Running), chat("c"))
        val loaded = ProjectScope(projects, null, chats = chats, userId = "me")
        assertEquals(listOf(ProjectActivityKind.Unread, ProjectActivityKind.Thinking, null), projects.take(3).map(loaded::mark))
        val counted = ProjectScope(projects, null, summaries = listOf(ProjectSummary("c", ownNeedsAttention = true)), chats = chats, userId = "me")
        assertEquals(listOf(null, null, ProjectActivityKind.NeedsAttention), projects.take(3).map(counted::mark))
    }

    @Test fun `the title tells about unread chats outside the open project`() {
        val here = listOf(chat("a", unread = true))
        assertFalse(ProjectScope(projects, "a", chats = here).unreadElsewhere)
        assertTrue(ProjectScope(projects, "a", chats = here).anyUnread)
        assertTrue(ProjectScope(projects, "b", chats = here).unreadElsewhere)
        assertTrue(ProjectScope(projects, "a", chats = here + chat(null, unread = true)).unreadElsewhere)
        assertTrue(ProjectScope(projects, "a", summaries = listOf(ProjectSummary("b", ownUnreadCount = 1))).unreadElsewhere)
        assertFalse(ProjectScope(projects, null, chats = here).unreadElsewhere)
    }

    @Test fun `unread chats of a working project outside the menu still count`() {
        val busy = ProjectSummary("e", ownRunning = true, ownUnreadCount = 1)
        val scope = ProjectScope(projects, null, summaries = listOf(busy))
        assertEquals(ProjectActivityKind.Thinking, scope.mark(projects.last()))
        assertTrue(scope.unreadOutside(projects.take(3)))
        assertFalse(scope.unreadOutside(projects))
        assertFalse("a project the app does not list", ProjectScope(projects, null, summaries = listOf(busy.copy(projectId = "x"))).unreadOutside(emptyList()))
    }

    @Test fun `a saved name shows until the projects load and goes with the scope`() {
        assertEquals("Saved", ProjectScope(emptyList(), "a", savedName = "Saved").name)
        assertEquals("Project a", ProjectScope(projects, "a", savedName = "Saved").name)
        assertNull(ProjectScope(emptyList(), null, savedName = "Saved").name)
    }
}
