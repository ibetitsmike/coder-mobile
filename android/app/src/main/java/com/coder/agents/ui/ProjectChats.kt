package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatFeed
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ownPins
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant

private const val shownChats = 10

/** The title of a chat starts where the name of its project starts: the tile is 20 dp wider than the symbol. */
private val chatIndent = 20.dp
private val titleInset = rowInset + 40.dp + 12.dp

/** Which projects of the list in a wide window show their chats. */
internal class ProjectExpansion {
    // A project that closed stays here, so that its chats are there when it opens again.
    private val projects = mutableStateMapOf<String, Boolean>()
    private var followed: Pair<String?, String?>? = null

    val known: Set<String> get() = projects.keys
    fun isExpanded(project: String): Boolean = projects[project] == true

    fun expand(project: String) {
        projects[project] = true
    }

    fun toggle(project: String) {
        projects[project] = !isExpanded(project)
    }

    /** Opens the [project] of the open [page] or [chat] once. It is null until the chat has loaded. */
    fun follow(page: String?, chat: String?, project: String?) {
        val open = page to chat
        if (open == followed) return
        followed = null
        expand(project ?: return)
        followed = open
    }
}

/** The chats below a project, in the order of its page. */
internal class ProjectChatRows(feed: List<ChatSummary>, morePages: Boolean, userId: String, openChat: String?) {
    val shown: List<ChatSummary> = (feed.ownPins(userId) + feed).distinctBy { it.id }.take(shownChats)
    val showsAll = feed.size > shownChats || morePages
    /** The row of the open chat. A subagent counts as the chat it belongs to. */
    val chosen: String? = openChat?.let { id -> shown.firstOrNull { row -> row.id == id || row.children.any { it.id == id } }?.id }
}

internal fun ChatFeed.projectRows(userId: String, openChat: String?): ProjectChatRows? =
    rows?.let { ProjectChatRows(it, nextOffset != null, userId, openChat) }

/** What the list of a wide window needs to show the chats below its projects. */
internal class ProjectChats(
    val host: String,
    val expansion: ProjectExpansion,
    val feeds: Map<String, ChatFeed>,
    val openChat: String?,
    val actions: ChatActionState,
    val onChat: (String) -> Unit,
)

internal fun LazyListScope.projectChats(project: String, chats: ProjectChats, rows: ProjectChatRows?, online: Boolean,
    now: Instant, onShowAll: () -> Unit) {
    val feed = chats.feeds[project]
    val key = "chats-$project"
    when {
        feed == null || rows == null && !feed.failed && online -> items(3, key = { "$key-loading-$it" }) {
            RowPlaceholder(20.dp, rowMargin() + chatIndent)
        }
        rows == null -> item(key = "$key-failed") { Failure(feed, chats.host, offline = !online) }
        else -> {
            if (rows.shown.isEmpty() && !feed.failed) item(key = "$key-empty") {
                Text(stringResource(R.string.projects_chats_empty),
                    Modifier.padding(start = rowMargin() + titleInset, end = rowMargin() + rowInset).padding(vertical = 12.dp),
                    style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            }
            items(rows.shown, key = { "$key-${it.id}" }) { row ->
                Box(Modifier.padding(horizontal = rowMargin())) {
                    ChatItem(row, now, chats.onChat, chats.actions, expansion = null, pane = true, selectedId = rows.chosen,
                        listRow = false, showsProject = false, indent = chatIndent)
                }
            }
            if (feed.failed) item(key = "$key-failed") { Failure(feed, chats.host, offline = false) }
            if (rows.showsAll) item(key = "$key-all") {
                Box(Modifier.padding(horizontal = rowMargin()).fillMaxWidth().flatRow(false)
                    .clickable(role = Role.Button, onClick = onShowAll).heightIn(min = 48.dp).padding(start = titleInset, end = rowInset),
                    contentAlignment = Alignment.CenterStart) {
                    Text(stringResource(R.string.projects_chats_all), style = CoderTheme.type.rowTitle, color = CoderTheme.colors.contentSecondary)
                }
            }
        }
    }
}

@Composable
private fun Failure(feed: ChatFeed, host: String, offline: Boolean) {
    // The text has a padding of 16 dp of its own.
    Box(Modifier.padding(start = rowMargin() + titleInset - 16.dp)) {
        if (offline) ChatsError(stringResource(R.string.offline_list), feed) else ChatsError(feed, host)
    }
}
