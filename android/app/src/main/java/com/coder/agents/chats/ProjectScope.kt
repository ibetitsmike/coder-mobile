package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

private const val keptProjects = 8

/** The project the chat list shows, and those chosen last. Kept on the device for each account. */
internal class ProjectScopeStore(read: (String) -> String? = { null }, private val save: (String, String?) -> Unit = { _, _ -> }) {
    var id = read("project-scope")
        private set

    /** The title until the projects load. */
    var name = read("project-scope.name")
        private set
    var recent by mutableStateOf(read("recent-projects").orEmpty().split('\n').filter { it.isNotEmpty() })
        private set

    /** Without a [name] the last one stays, because the projects have not loaded. */
    fun choose(id: String?, name: String?) {
        if (id != this.id) save("project-scope", id)
        val shown = if (id == null) null else name ?: this.name.takeIf { id == this.id }
        if (shown != this.name) save("project-scope.name", shown)
        this.id = id
        this.name = shown
        if (id == null || id == recent.firstOrNull()) return
        recent = (listOf(id) + (recent - id)).take(keptProjects)
        save("recent-projects", recent.joinToString("\n"))
    }
}

/** What the list's title and its menu show (DECISIONS O8). */
internal class ProjectScope(
    val projects: List<ChatProject>,
    val id: String?,
    private val savedName: String? = null,
    private val recent: List<String> = emptyList(),
    private val summaries: List<ProjectSummary>? = null,
    private val chats: List<ChatSummary> = emptyList(),
    userId: String = "",
) {
    val active = projects.firstOrNull { it.id == id }
    val name = active?.name ?: savedName.takeIf { id != null }
    private val activity = summaries?.associate { it.projectId to activityOf(it) } ?: loadedActivity(chats, userId)

    /** Needs attention, working or unread. */
    fun mark(project: ChatProject): ProjectActivityKind? = activity[project.id]?.kind?.takeIf { it < ProjectActivityKind.Read }

    // The summaries leave out chats in no project, so the loaded chats count too.
    private fun unread(where: (String?) -> Boolean) = summaries?.any { it.ownUnreadCount > 0 && where(it.projectId) } == true ||
        chats.any { it.unread && !it.archived && where(it.projectId) }

    val anyUnread = unread { true }

    /** A mark can hide unread chats behind working or needs attention, so this does not use it. */
    fun unreadOutside(shown: List<ChatProject>) = unread { id -> projects.any { it.id == id && it !in shown } }
    val unreadElsewhere = id != null && unread { it != id }

    /** Pinned projects first. Those that do not fit leave their row to "All projects", but never the open or the recent ones first. */
    fun menu(capacity: Int): List<ChatProject> {
        val pinned = summaries.orEmpty().filter { it.pinned }.sortedBy { it.pinOrder }.map { it.projectId }
        val order = (pinned + projects.map { it.id }).distinct()
        val shown = if (projects.size <= capacity) order
            else (pinned + listOfNotNull(id) + recent + order).distinct().filter { known -> projects.any { it.id == known } }.take(capacity - 1)
        return order.filter { it in shown }.mapNotNull { known -> projects.firstOrNull { it.id == known } }
    }
}
