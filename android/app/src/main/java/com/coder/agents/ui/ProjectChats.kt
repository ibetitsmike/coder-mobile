package com.coder.agents.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatFeed
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.chat
import com.coder.agents.chats.ownPins
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** The title of a chat starts where the name of its project starts: the tile is 20 dp wider than the symbol. */
private val chatIndent = 20.dp
private val titleInset = rowInset + 40.dp + 12.dp

/** Which projects of the list in a wide window show their chats. */
internal class ProjectExpansion {
    // A project that closed stays here, so that its chats are there when it opens again. They load only while it is open.
    private val projects = mutableStateMapOf<String, Boolean>()
    private var followed: Pair<String?, String?>? = null
    private var found: String? = null
    private var missing: String? = null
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

    /** The list does not move for this chat any more. */
    fun found(chat: String?) {
        found = chat
    }

    /** Looks for a chat that was opened elsewhere, once. [show] gets whether its row had to load. */
    suspend fun find(chat: String, feed: ChatFeed, show: suspend (Boolean) -> Unit) {
        if (chat == found) return
        // Here, so that a tap during the search counts.
        found = chat
        val loaded = feed.rows?.chat(chat) == null
        // An archived chat is in no list, and each return would load further pages for it.
        if (loaded && chat == missing) return
        if (feed.seek(chat)) show(loaded) else if (!feed.seekFailed) missing = chat
    }
}

/** What stands below an open project, one for each item of the list. */
internal sealed interface ProjectChatItem {
    data class Chat(val row: ChatSummary) : ProjectChatItem
    data class Loading(val index: Int) : ProjectChatItem
    data object More : ProjectChatItem
    data object Empty : ProjectChatItem
    data object Failed : ProjectChatItem
}

private fun projectChatKey(project: String, item: ProjectChatItem) =
    "chats-$project-${if (item is ProjectChatItem.Chat) item.row.id else item.toString()}"

/** In the order of the project's page. [more] stands for a page that can load. */
internal fun projectChatItems(feed: List<ChatSummary>?, more: Boolean, failed: Boolean, online: Boolean, userId: String): List<ProjectChatItem> = buildList {
    when {
        feed != null -> {
            (feed.ownPins(userId) + feed).distinctBy { it.id }.mapTo(this) { ProjectChatItem.Chat(it) }
            if (failed) add(ProjectChatItem.Failed) else if (more) add(ProjectChatItem.More) else if (isEmpty()) add(ProjectChatItem.Empty)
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
    /** Null until it is known. */
    val openProject: String?,
    val openChat: String?,
    val actions: ChatActionState,
    val onChat: (String) -> Unit,
) {
    /** Builds the list again only when the chats of this [project] change. */
    @Composable
    fun items(project: String, online: Boolean): List<ProjectChatItem> {
        val feed = feeds[project]
        val more = feed?.nextOffset != null && !feed.refreshing
        val failed = feed?.failed == true
        val userId = actions.source.userId
        return remember(feed?.rows, more, failed, online, userId) { projectChatItems(feed?.rows, more, failed, online, userId) }
    }

    fun chosen(items: List<ProjectChatItem>) = items.chosen(openChat, expansion.subagents)

    fun open(chat: String) {
        expansion.found(chat)
        onChat(chat)
    }

    /** Shows the chat after or before the open one. */
    fun step(next: Boolean, places: ProjectPlaces, listState: LazyListState) {
        val items = places.mapNotNull { it?.second }
        val chat = items.chatIds(expansion.subagents).neighbor(chosen(items), next) ?: return
        val index = places.of(chat)
        if (!listState.shows(places, index)) listState.requestScrollToItem(index)
        open(chat)
    }
}

/** The items of the list: a chat with its project, and null for headings and projects. */
internal typealias ProjectPlaces = List<Pair<String, ProjectChatItem>?>

private fun ProjectPlaces.of(chat: String) = indexOfFirst { place ->
    val row = (place?.second as? ProjectChatItem.Chat)?.row
    row != null && (row.id == chat || row.children.any { it.id == chat })
}

private fun LazyListState.shows(places: ProjectPlaces, index: Int): Boolean {
    val key = places.getOrNull(index)?.let { (project, item) -> projectChatKey(project, item) }
    val item = layoutInfo.visibleItemsInfo.firstOrNull { it.key == key } ?: return false
    return item.offset >= layoutInfo.viewportStartOffset && item.offset + item.size <= layoutInfo.viewportEndOffset
}

/** Brings the row of a chat that was opened elsewhere into view. */
@Composable
internal fun ShowOpenChat(chats: ProjectChats, places: () -> ProjectPlaces, listState: LazyListState) {
    val currentPlaces by rememberUpdatedState(places)
    val chat = chats.openChat
    val feed = chats.openProject?.takeIf(chats.expansion::isExpanded)?.let(chats.feeds::get)
    LaunchedEffect(chat, feed) {
        if (chat == null) chats.expansion.found(null)
        if (chat == null || feed == null) return@LaunchedEffect
        // Who scrolls in the meantime stays there.
        var moved = false
        val hand = launch { snapshotFlow { listState.isScrollInProgress }.first { it }.also { moved = true } }
        chats.expansion.find(chat, feed) { loaded ->
            // New rows need a place in the list first. A search of the projects can hide them.
            val index = withTimeoutOrNull(1_000) { snapshotFlow { currentPlaces().of(chat) }.first { it >= 0 } } ?: return@find
            if (loaded || listState.layoutInfo.visibleItemsInfo.isEmpty()) withFrameNanos { }
            if (!moved && !listState.shows(currentPlaces(), index)) {
                listState.requestScrollToItem(index, -listState.layoutInfo.viewportSize.height / 3)
            }
        }
        hand.cancel()
    }
}

internal fun LazyListScope.projectChats(project: String, chats: ProjectChats, items: List<ProjectChatItem>, chosen: String?,
    online: Boolean, now: Instant) {
    items(items, key = { projectChatKey(project, it) }) { item ->
        when (item) {
            is ProjectChatItem.Loading -> RowPlaceholder(20.dp, rowMargin() + chatIndent)
            ProjectChatItem.Empty -> Text(stringResource(R.string.projects_chats_empty),
                Modifier.padding(start = rowMargin() + titleInset, end = rowMargin() + rowInset).padding(vertical = 12.dp),
                style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            is ProjectChatItem.Chat -> Column(Modifier.padding(horizontal = rowMargin())) {
                ChatItem(item.row, now, chats::open, chats.actions, chats.expansion.subagents, pane = true, selectedId = chosen,
                    listRow = false, showsProject = false, indent = chatIndent)
            }
            ProjectChatItem.Failed -> chats.feeds[project]?.let { Failure(it, chats.host, offline = !online && it.rows == null) }
            ProjectChatItem.More -> chats.feeds[project]?.let { feed ->
                LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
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
