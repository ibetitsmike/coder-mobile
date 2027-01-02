package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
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
    // A project that closed stays here, so that its chats are there when it opens again. They load only while it is open.
    private val projects = mutableStateMapOf<String, Boolean>()
    private var followed: Pair<String?, String?>? = null
    /** Of the chats in this list. Agents has its own. */
    val subagents = SubagentExpansion()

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
internal class ProjectChatRows(feed: List<ChatSummary>, morePages: Boolean, userId: String) {
    val shown: List<ChatSummary> = (feed.ownPins(userId) + feed).distinctBy { it.id }.take(shownChats)
    val showsAll = feed.size > shownChats || morePages
}

/** What stands below an open project, one for each item of the list. */
internal sealed interface ProjectChatItem {
    data class Chat(val row: ChatSummary) : ProjectChatItem
    data class Loading(val index: Int) : ProjectChatItem
    data object Empty : ProjectChatItem
    data object Failed : ProjectChatItem
    data object ShowAll : ProjectChatItem
}

private fun projectChatKey(project: String, item: ProjectChatItem) =
    "chats-$project-${if (item is ProjectChatItem.Chat) item.row.id else item.toString()}"

internal fun projectChatItems(rows: ProjectChatRows?, failed: Boolean, online: Boolean): List<ProjectChatItem> = buildList {
    when {
        rows != null -> {
            if (rows.shown.isEmpty() && !failed) add(ProjectChatItem.Empty)
            rows.shown.mapTo(this) { ProjectChatItem.Chat(it) }
            if (failed) add(ProjectChatItem.Failed)
            if (rows.showsAll) add(ProjectChatItem.ShowAll)
        }
        failed || !online -> add(ProjectChatItem.Failed)
        else -> repeat(3) { add(ProjectChatItem.Loading(it)) }
    }
}

/** The ids of the rows that show, each chat with the subagents that are open below it. */
internal fun List<ProjectChatItem>.chatIds(subagents: SubagentExpansion): List<String> =
    filterIsInstance<ProjectChatItem.Chat>().flatMap { (row) ->
        listOf(row.id) + if (subagents.isExpanded(row.id)) row.children.map { it.id } else emptyList()
    }

/** The row of the open [chat], or the one it belongs to while the subagents are closed. Null when neither shows. */
internal fun List<ProjectChatItem>.chosen(chat: String?, subagents: SubagentExpansion): String? {
    if (chat in chatIds(subagents)) return chat
    return filterIsInstance<ProjectChatItem.Chat>().firstOrNull { (row) -> row.children.any { it.id == chat } }?.row?.id
}

/** What the list of a wide window needs to show the chats below its projects. */
internal class ProjectChats(
    val host: String,
    val expansion: ProjectExpansion,
    val feeds: Map<String, ChatFeed>,
    val openChat: String?,
    val actions: ChatActionState,
    val onChat: (String) -> Unit,
) {
    /** Empty for a closed project. */
    fun items(project: String, online: Boolean): List<ProjectChatItem> {
        if (!expansion.isExpanded(project)) return emptyList()
        val feed = feeds[project]
        val rows = feed?.rows?.let { ProjectChatRows(it, feed.nextOffset != null, actions.source.userId) }
        return projectChatItems(rows, feed?.failed == true, online)
    }

    fun chosen(items: List<ProjectChatItem>) = items.chosen(openChat, expansion.subagents)

    /** Shows the chat after or before the open one. [list] has the chats at their places in the list, and null for the rest. */
    fun step(next: Boolean, list: List<Pair<String, ProjectChatItem>?>, listState: LazyListState) {
        val items = list.mapNotNull { it?.second }
        val chat = items.chatIds(expansion.subagents).neighbor(chosen(items), next) ?: return
        val index = list.indexOfFirst { at ->
            val row = (at?.second as? ProjectChatItem.Chat)?.row
            row != null && (row.id == chat || row.children.any { it.id == chat })
        }
        val key = list[index]?.let { (project, item) -> projectChatKey(project, item) }
        if (listState.layoutInfo.visibleItemsInfo.none { it.key == key }) listState.requestScrollToItem(index)
        onChat(chat)
    }
}

internal fun LazyListScope.projectChats(project: String, chats: ProjectChats, items: List<ProjectChatItem>, chosen: String?,
    online: Boolean, now: Instant, onShowAll: () -> Unit) {
    items(items, key = { projectChatKey(project, it) }) { item ->
        when (item) {
            is ProjectChatItem.Loading -> RowPlaceholder(20.dp, rowMargin() + chatIndent)
            ProjectChatItem.Empty -> Text(stringResource(R.string.projects_chats_empty),
                Modifier.padding(start = rowMargin() + titleInset, end = rowMargin() + rowInset).padding(vertical = 12.dp),
                style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            is ProjectChatItem.Chat -> Column(Modifier.padding(horizontal = rowMargin())) {
                ChatItem(item.row, now, chats.onChat, chats.actions, chats.expansion.subagents, pane = true, selectedId = chosen,
                    listRow = false, showsProject = false, indent = chatIndent)
            }
            ProjectChatItem.Failed -> chats.feeds[project]?.let { Failure(it, chats.host, offline = !online && it.rows == null) }
            ProjectChatItem.ShowAll -> Box(Modifier.padding(horizontal = rowMargin()).fillMaxWidth().flatRow(false)
                .clickable(role = Role.Button, onClick = onShowAll).heightIn(min = 48.dp).padding(start = titleInset, end = rowInset),
                contentAlignment = Alignment.CenterStart) {
                Text(stringResource(R.string.projects_chats_all), style = CoderTheme.type.rowTitle, color = CoderTheme.colors.contentSecondary)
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
