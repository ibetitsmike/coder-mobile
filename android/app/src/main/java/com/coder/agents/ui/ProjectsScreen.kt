package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatFeed
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ProjectActivity
import com.coder.agents.chats.ProjectActivityKind
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.ProjectRow
import com.coder.agents.chats.ProjectTab
import com.coder.agents.chats.loadedActivity
import com.coder.agents.chats.projectGroups
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

// Screen 15, the projects list (docs/06 section 7.2), with pins first in pin
// order and the others by last activity. A server without the summaries route
// (404) falls back to the loaded chats' activity and sorts by name.
@Composable
internal fun ProjectsScreen(
    source: ChatSource,
    pins: ProjectPins?,
    projects: List<ChatProject>?,
    projectError: Boolean,
    feed: ChatFeed?,
    listState: LazyListState,
    refreshProjects: () -> Unit,
    onOpen: (ChatProject) -> Unit,
    canCreate: Boolean,
    onCreate: () -> Unit,
    onEdit: (ChatProject) -> Unit,
    onDelete: (ChatProject) -> Unit,
    onBack: () -> Unit,
    // Only a wide window has the search so far.
    search: PageSearch,
    // The project whose page or chat shows beside the list. Back belongs to that page.
    selected: String? = null,
    beside: Boolean = false,
    /** Null where the list stands alone, and a project opens only its page. */
    chats: ProjectChats? = null,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val now = rememberNow(30_000)
    val snackbar = remember { SnackbarHostState() }
    val online by source.online.collectAsState()
    fun reload() {
        refreshProjects()
        chats?.run { feeds.values.forEach { it.refresh() } }
        scope.loadPins(pins)
    }
    BackHandler(enabled = !beside && !LocalListAlone.current, onBack = onBack)
    val summaries = pins?.summaries
    val failure = pins?.failure
    val wide = LocalWideHeader.current != null
    val groups = remember(projects, summaries, now, search.text, wide) {
        if (projects == null) emptyList()
        else projectGroups(if (wide) projects.named(search.text) else projects, summaries, source.userId,
            loadedActivity(feed?.rows.orEmpty(), source.userId))
    }
    // The rows wait for the projects and, when the server has them, the summaries.
    val loading = projects == null || (pins != null && !pins.routesMissing && failure == null && summaries == null)
    val below = if (chats == null) emptyMap() else groups.flatMap { it.second }.map { it.project.id }.filter(chats.expansion::isExpanded)
        .associateWith { key(it) { chats.items(it, online) } }
    val chosen = chats?.let { below.values.firstNotNullOfOrNull(it::chosen) }
    // As the list below: headings and projects have a place too.
    fun places(): ProjectPlaces = groups.flatMap { (_, rows) ->
        listOf(null) + rows.flatMap { row -> listOf(null) + below[row.project.id].orEmpty().map { row.project.id to it } }
    }
    KeyShortcuts {
        val next = it == KeyShortcut.NextChat
        if (chats == null || !next && it != KeyShortcut.PreviousChat) return@KeyShortcuts false
        chats.step(next, places(), listState)
        true
    }
    if (chats != null && !loading) ShowOpenChat(chats, { places() }, listState)
    Column(Modifier.fillMaxSize().pageInsets()) {
        PageHeader(R.string.projects_title, search.takeIf { wide })
        PullToRefreshBox(isRefreshing = false, onRefresh = ::reload, modifier = Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(bottom = if (canCreate) 88.dp else 32.dp)) {
                when {
                    // A failed refresh keeps the rows that are already loaded.
                    projectError && projects == null || failure != null && summaries == null -> item {
                        Column(Modifier.padding(horizontal = rowMargin() + rowInset, vertical = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(stringResource(R.string.action_projects_failed), style = type.body)
                            TextButton(onClick = ::reload) { Text(stringResource(R.string.chat_retry)) }
                        }
                    }
                    loading -> items(3) { RowPlaceholder(40.dp) }
                    groups.isEmpty() -> item {
                        Column(Modifier.fillParentMaxWidth().padding(horizontal = rowMargin() + rowInset, vertical = 48.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            if (wide && search.text.isNotBlank()) Text(stringResource(R.string.projects_no_matches), style = type.listTitle)
                            else Text(stringResource(R.string.projects_empty_yours_title), style = type.listTitle)
                            if (!wide || search.text.isBlank()) Text(stringResource(R.string.projects_empty_yours_description),
                                style = type.bodySmall, color = colors.contentSecondary)
                        }
                    }
                    else -> {
                        for ((group, rows) in groups) {
                            item(key = "heading-${group.name}") {
                                ListHeading(if (group == ProjectTab.Yours) R.string.projects_tab_yours else R.string.projects_tab_shared)
                            }
                            val pinnedRows = rows.filter { it.pinned }
                            for (row in rows) {
                                val id = row.project.id
                                item(key = "${group.name}-$id") {
                                    ProjectItem(row, pinnedRows, now, id == selected && chosen == null, pins, snackbar, onOpen, onEdit, onDelete,
                                        chats?.expansion?.isExpanded(id)) { chats?.expansion?.toggle(id) }
                                }
                                if (chats != null) projectChats(id, chats, below[id].orEmpty(), chosen, online, now)
                            }
                        }
                    }
                }
            }
            if (canCreate) {
                CreateButton(HomeTab.Projects, Modifier.align(Alignment.BottomEnd).padding(16.dp), onCreate)
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding())
        }
    }
}

internal fun List<ChatProject>.named(search: String): List<ChatProject> =
    if (search.isBlank()) this else filter { it.name.contains(search.trim(), ignoreCase = true) }

@Composable
private fun ProjectItem(
    row: ProjectRow,
    rows: List<ProjectRow>,
    now: Instant,
    current: Boolean,
    pins: ProjectPins?,
    snackbar: SnackbarHostState,
    onOpen: (ChatProject) -> Unit,
    onEdit: (ChatProject) -> Unit,
    onDelete: (ChatProject) -> Unit,
    /** Null without chats below the project. */
    expanded: Boolean?,
    onToggle: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    val menuLabel = stringResource(R.string.projects_actions)
    val actions = buildList {
        if (pins?.canPin == true) {
            add(if (row.pinned) ProjectMenuAction.Unpin else ProjectMenuAction.Pin)
            if (row.pinned) {
                val index = rows.indexOfFirst { it.project.id == row.project.id }
                if (index > 0) add(ProjectMenuAction.MoveUp)
                if (index < rows.size - 1) add(ProjectMenuAction.MoveDown)
            }
        }
        if (row.project.update) add(ProjectMenuAction.Edit)
        if (row.project.delete) add(ProjectMenuAction.Delete)
    }
    val summary = listOfNotNull(
        row.project.name,
        row.project.description.ifBlank { null },
    ).joinToString(", ")
    val value = buildString {
        if (row.pinned) append(stringResource(R.string.projects_pinned)).append(". ")
        append(activityLabel(row.activity, spoken = true)).append(". ")
        // The row shows these beside what needs the user.
        if (row.activity.kind != ProjectActivityKind.Unread && row.unread > 0) {
            append(pluralStringResource(R.plurals.projects_a11y_unread, row.unread, row.unread)).append(". ")
        }
        if (row.chats != null && row.chats > 0) {
            append(pluralStringResource(R.plurals.projects_page_chats_count, row.chats, row.chats)).append(". ")
        }
        membersText(row.project)?.let { append(it).append(". ") }
        row.lastActivityAt?.let {
            append(stringResource(R.string.projects_last_activity, relativeTime(it, now))).append(". ")
        }
    }
    val description = value.ifBlank { row.project.name }
    val state = expanded?.let { stringResource(if (it) R.string.receipt_expanded else R.string.receipt_collapsed) }
    val toggleLabel = stringResource(if (expanded == true) R.string.projects_chats_hide else R.string.projects_chats_show)
    Row(Modifier.padding(horizontal = rowMargin()).fillMaxWidth().flatRow(current), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).combinedClickable(onClick = { onOpen(row.project) },
            onLongClickLabel = menuLabel, onLongClick = { if (actions.isNotEmpty()) menu = true })
            .clearAndSetSemantics {
                contentDescription = "${summary.trimEnd('.')}. $description"
                if (current) selected = true
                if (state != null) {
                    stateDescription = state
                    customActions = listOf(CustomAccessibilityAction(toggleLabel) { onToggle(); true })
                }
            }) {
            ProjectRowContent(row, hasDisclosure = expanded != null)
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                for (action in actions) {
                    val message = snackbarMessage(action)
                    DropdownMenuItem(
                        text = { Text(action.label(), style = type.body) },
                        leadingIcon = { Icon(painterResource(action.icon), null, Modifier.size(20.dp)) },
                        onClick = {
                            menu = false
                            if (action == ProjectMenuAction.Edit) onEdit(row.project)
                            else if (action == ProjectMenuAction.Delete) onDelete(row.project)
                            else scope.launch { action.run(pins, row, rows.map { it.project.id }, message, snackbar) }
                        })
                }
            }
        }
        if (expanded != null) IconButton(onClick = onToggle) {
            Icon(painterResource(R.drawable.ic_conversation_chevron), toggleLabel,
                Modifier.size(20.dp).disclosure(expanded), tint = colors.contentSecondary)
        }
    }
}

/** The description, the members and the last activity are on the project's page, and screen readers say them here. */
@Composable
private fun ProjectRowContent(row: ProjectRow, hasDisclosure: Boolean) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val largeText = LocalDensity.current.fontScale > largeTextScale
    Row(Modifier.fillMaxWidth().heightIn(min = 61.dp)
        .padding(start = rowInset, end = if (hasDisclosure) 0.dp else rowInset, top = 8.dp, bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        IconTile(row.project.name, row.project.icon, size = 40.dp)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(row.project.name, style = type.rowTitle, maxLines = if (largeText) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
                if (row.pinned) Icon(painterResource(R.drawable.ic_action_pin), null, Modifier.size(12.dp),
                    tint = colors.contentSecondary)
            }
            ProjectDetails(row, largeText, hasDisclosure)
        }
    }
}

@Composable
private fun ProjectDetails(row: ProjectRow, wraps: Boolean, narrow: Boolean) {
    val colors = CoderTheme.colors
    val activity = row.activity
    val unread = if (row.chats == null && activity.kind == ProjectActivityKind.Unread) activity.count else row.unread
    val chats = when {
        row.chats == 0 -> stringResource(R.string.projects_activity_none)
        row.chats != null -> pluralStringResource(R.plurals.projects_page_chats_count, row.chats, row.chats)
        activity.kind == ProjectActivityKind.Read || activity.kind == ProjectActivityKind.NoChats -> activityLabel(activity)
        else -> null
    }
    @Composable
    fun part(text: String, color: Color = colors.contentSecondary, last: Boolean = false, mark: (@Composable () -> Unit)? = null) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            mark?.invoke()
            Text(text, Modifier.weight(1f, fill = false), style = CoderTheme.type.listSupporting, color = color,
                maxLines = if (wraps) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
            if (last && row.project.memberCount > 0 && !row.project.ownerOnly) {
                Icon(painterResource(R.drawable.ic_shared), null, Modifier.size(14.dp), tint = colors.contentSecondary)
            }
        }
    }
    val parts: @Composable () -> Unit = {
        val alone = unread == 0 && chats == null
        when (activity.kind) {
            ProjectActivityKind.NeedsAttention -> part(activityLabel(activity), colors.contentWarning, alone) {
                Icon(painterResource(R.drawable.ic_needs_you), null, Modifier.size(14.dp), tint = colors.contentWarning)
            }
            ProjectActivityKind.Thinking -> part(activityLabel(activity), last = alone) {
                CoderSpinner(size = 12.dp, tint = colors.contentSecondary)
            }
            else -> Unit
        }
        if (unread > 0) part(pluralStringResource(R.plurals.projects_activity_unread, unread, unread), last = chats == null) {
            Box(Modifier.size(8.dp).background(colors.contentLink, CircleShape))
        }
        if (chats != null) part(chats, last = true)
    }
    // Beside a page a part that does not fit goes away as a whole.
    if (wraps || narrow) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically,
        maxLines = if (wraps) Int.MAX_VALUE else 1) { parts() }
    else Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { parts() }
}

private enum class ProjectMenuAction(val icon: Int) {
    Pin(R.drawable.ic_action_pin), Unpin(R.drawable.ic_action_unpin),
    MoveUp(R.drawable.ic_up), MoveDown(R.drawable.ic_down),
    Edit(R.drawable.ic_queue_edit), Delete(R.drawable.ic_trash);

    @Composable
    fun label(): String = when (this) {
        Pin -> stringResource(R.string.projects_pin)
        Unpin -> stringResource(R.string.projects_unpin)
        MoveUp -> stringResource(R.string.projects_move_up)
        MoveDown -> stringResource(R.string.projects_move_down)
        Edit -> stringResource(R.string.projects_edit)
        Delete -> stringResource(R.string.projects_delete)
    }

    suspend fun run(
        pins: ProjectPins?,
        row: ProjectRow,
        shown: List<String>,
        message: String,
        snackbar: SnackbarHostState,
    ) {
        pins ?: return
        try {
            when (this) {
                Pin -> pins.pin(row.project)
                Unpin -> pins.unpin(row.project)
                MoveUp -> pins.movePinned(row.project.id, shown, by = -1)
                MoveDown -> pins.movePinned(row.project.id, shown, by = 1)
                Edit, Delete -> {}
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            snackbar.showSnackbar(message)
        }
    }
}

@Composable
private fun snackbarMessage(action: ProjectMenuAction): String = when (action) {
    ProjectMenuAction.Pin -> stringResource(R.string.projects_pin_failed)
    ProjectMenuAction.Unpin -> stringResource(R.string.projects_unpin_failed)
    ProjectMenuAction.MoveUp, ProjectMenuAction.MoveDown -> stringResource(R.string.projects_reorder_failed)
    ProjectMenuAction.Edit, ProjectMenuAction.Delete -> ""
}

@Composable
private fun activityLabel(activity: ProjectActivity, spoken: Boolean = false): String {
    val kind = activity.kind
    return when (kind) {
        ProjectActivityKind.NeedsAttention -> stringResource(R.string.projects_activity_needs_attention)
        ProjectActivityKind.Thinking -> stringResource(R.string.projects_activity_thinking)
        ProjectActivityKind.Unread ->
            if (spoken) pluralStringResource(R.plurals.projects_a11y_unread, activity.count, activity.count)
            else pluralStringResource(R.plurals.projects_activity_unread, activity.count, activity.count)
        ProjectActivityKind.Read ->
            if (spoken) pluralStringResource(R.plurals.projects_a11y_read, activity.count, activity.count)
            else pluralStringResource(R.plurals.projects_activity_read, activity.count, activity.count)
        ProjectActivityKind.NoChats -> stringResource(R.string.projects_activity_none)
    }
}

// "Only you" for an owner without other members or groups, else the web's
// formatProjectMembers: "Everyone", the members, then the other groups.
@Composable
internal fun membersText(project: ChatProject): String? {
    if (project.memberCount <= 0) return null
    if (project.ownerOnly) return stringResource(R.string.projects_only_you)
    return membersText(project.memberCount, project.groupCount, project.sharedWithEveryone)
}

// formatProjectMembers (projectAccess.ts): the Everyone group is named instead
// of counted, because it reaches the whole organization.
@Composable
internal fun membersText(members: Int, groupCount: Int, everyone: Boolean): String {
    val parts = mutableListOf<String>()
    if (everyone) parts.add(stringResource(R.string.projects_everyone))
    parts.add(if (members == 1) stringResource(R.string.projects_member_one)
        else stringResource(R.string.projects_member_many, members))
    val groups = if (everyone) groupCount - 1 else groupCount
    if (groups > 0) parts.add(if (groups == 1) stringResource(R.string.projects_group_one)
        else stringResource(R.string.projects_group_many, groups))
    return parts.joinToString(", ")
}

// One summaries load, shared by the pull to refresh and the Retry buttons.
private fun CoroutineScope.loadPins(pins: ProjectPins?) = launch {
    try {
        pins?.load()
    } catch (e: CancellationException) {
        throw e
    }
}
