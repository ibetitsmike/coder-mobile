package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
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
    // The project whose page or chat shows beside the list. Back belongs to that page.
    selected: String? = null,
    beside: Boolean = false,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val now = rememberNow(30_000)
    val snackbar = remember { SnackbarHostState() }
    fun reload() {
        refreshProjects()
        scope.loadPins(pins)
    }
    BackHandler(enabled = !beside && !LocalListAlone.current, onBack = onBack)
    val summaries = pins?.summaries
    val failure = pins?.failure
    // Only a wide window has the search so far.
    var search by rememberSaveable { mutableStateOf("") }
    var searchOpen by rememberSaveable { mutableStateOf(false) }
    val wide = LocalWideHeader.current != null
    val groups = remember(projects, summaries, now, search, wide) {
        if (projects == null) emptyList()
        else projectGroups(if (wide) projects.named(search) else projects, summaries, source.userId,
            loadedActivity(feed?.rows.orEmpty(), source.userId))
    }
    // The rows wait for the projects and, when the server has them, the summaries.
    val loading = projects == null || (pins != null && !pins.routesMissing && failure == null && summaries == null)
    Column(Modifier.fillMaxSize().pageInsets()) {
        PageHeader(R.string.projects_title, if (!wide) null else {
            PageSearch(search, { search = it }, R.string.projects_search, searchOpen, { searchOpen = it })
        })
        PullToRefreshBox(isRefreshing = false, onRefresh = ::reload, modifier = Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(
                start = 16.dp, end = 16.dp, top = 4.dp, bottom = if (canCreate) 88.dp else 32.dp)) {
                when {
                    // A failed refresh keeps the rows that are already loaded.
                    projectError && projects == null || failure != null && summaries == null -> item {
                        Column(Modifier.padding(vertical = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(stringResource(R.string.action_projects_failed), style = type.body)
                            TextButton(onClick = ::reload) { Text(stringResource(R.string.chat_retry)) }
                        }
                    }
                    loading -> items(3) {
                        Box(Modifier.padding(vertical = 4.dp).fillMaxWidth().height(72.dp)
                            .background(colors.surfaceSecondary, RoundedCornerShape(14.dp)))
                    }
                    groups.isEmpty() -> item {
                        Column(Modifier.fillParentMaxWidth().padding(vertical = 48.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            if (wide && search.isNotBlank()) Text(stringResource(R.string.projects_no_matches), style = type.listTitle)
                            else Text(stringResource(R.string.projects_empty_yours_title), style = type.listTitle)
                            if (!wide || search.isBlank()) Text(stringResource(R.string.projects_empty_yours_description),
                                style = type.bodySmall, color = colors.contentSecondary)
                        }
                    }
                    else -> {
                        for ((group, rows) in groups) {
                            item(key = "heading-${group.name}") {
                                Text(
                                    stringResource(if (group == ProjectTab.Yours) R.string.projects_tab_yours
                                        else R.string.projects_tab_shared),
                                    Modifier.padding(start = 12.dp, top = 18.dp, bottom = 8.dp).semantics { heading() },
                                    style = type.label, color = colors.contentSecondary,
                                )
                            }
                            val pinnedRows = rows.filter { it.pinned }
                            itemsIndexed(rows, key = { _, row -> "${group.name}-${row.project.id}" }) { index, row ->
                                ProjectRowCard(row, rows, pinnedRows, index, now, row.project.id == selected, pins, snackbar, onOpen, onEdit, onDelete)
                            }
                        }
                    }
                }
            }
            if (canCreate) {
                CreateButton(R.string.projects_new, Modifier.align(Alignment.BottomEnd).padding(16.dp), onCreate)
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding())
        }
    }
}

internal fun List<ChatProject>.named(search: String): List<ChatProject> =
    if (search.isBlank()) this else filter { it.name.contains(search.trim(), ignoreCase = true) }

@Composable
private fun ProjectRowCard(
    row: ProjectRow,
    rows: List<ProjectRow>,
    actionRows: List<ProjectRow>,
    index: Int,
    now: Instant,
    current: Boolean,
    pins: ProjectPins?,
    snackbar: SnackbarHostState,
    onOpen: (ChatProject) -> Unit,
    onEdit: (ChatProject) -> Unit,
    onDelete: (ChatProject) -> Unit,
) {
    Column(Modifier.listCard(index == 0, index == rows.lastIndex, 14.dp)) {
        if (index > 0) ListDivider(52.dp)
        ProjectItem(row, actionRows, now, current, pins, snackbar, onOpen, onEdit, onDelete)
    }
}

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
    val wide = LocalWideHeader.current != null
    val value = buildString {
        if (row.pinned) append(stringResource(R.string.projects_pinned)).append(". ")
        append(activityLabel(row.activity, spoken = true)).append(". ")
        // The row shows these beside what needs the user.
        if (wide && row.activity.kind != ProjectActivityKind.Unread && row.unread > 0) {
            append(pluralStringResource(R.plurals.projects_a11y_unread, row.unread, row.unread)).append(". ")
        }
        if (wide && row.chats != null && row.chats > 0) {
            append(pluralStringResource(R.plurals.projects_page_chats_count, row.chats, row.chats)).append(". ")
        }
        membersText(row.project)?.let { append(it).append(". ") }
        row.lastActivityAt?.let {
            append(stringResource(R.string.projects_last_activity, relativeTime(it, now))).append(". ")
        }
    }
    val description = value.ifBlank { row.project.name }
    Column(Modifier.fillMaxWidth().background(selectionColor(current, colors.surfaceSelected)).combinedClickable(onClick = { onOpen(row.project) },
        onLongClickLabel = menuLabel, onLongClick = { if (actions.isNotEmpty()) menu = true })
        .clearAndSetSemantics {
            contentDescription = "${summary.trimEnd('.')}. $description"
            if (current) selected = true
        }) {
        if (LocalWideHeader.current != null) WideProjectRow(row)
        else Row(Modifier.fillMaxWidth().heightIn(min = 72.dp).padding(start = 16.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            IconTile(row.project.name, row.project.icon, size = 40.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(row.project.name, style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false))
                    if (row.pinned) Icon(painterResource(R.drawable.ic_action_pin), null, Modifier.size(12.dp),
                        tint = colors.contentSecondary)
                }
                if (row.project.description.isNotBlank()) {
                    Text(row.project.description, style = type.caption, color = colors.contentSecondary,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                ProjectMetadata(row, now)
            }
            Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                Modifier.size(16.dp).alpha(0.9f), tint = colors.contentSecondary)
        }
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
}

/** The name and the counts. The description is on the project's page. */
@Composable
private fun WideProjectRow(row: ProjectRow) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 12.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        IconTile(row.project.name, row.project.icon, size = 24.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(row.project.name, style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
                if (row.pinned) Icon(painterResource(R.drawable.ic_action_pin), null, Modifier.size(12.dp),
                    tint = colors.contentSecondary)
            }
            val chats = when (row.chats) {
                null -> null
                0 -> stringResource(R.string.projects_activity_none)
                else -> pluralStringResource(R.plurals.projects_page_chats_count, row.chats, row.chats)
            }
            val shared = row.project.memberCount > 0 && !row.project.ownerOnly
            if (chats != null || shared) Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (chats != null) Text(if (shared) "$chats ·" else chats, Modifier.weight(1f, fill = false), style = type.caption, color = colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (shared) Icon(painterResource(R.drawable.ic_shared), null, Modifier.size(12.dp), tint = colors.contentSecondary)
            }
        }
        when (row.activity.kind) {
            ProjectActivityKind.NeedsAttention ->
                Icon(painterResource(R.drawable.ic_needs_you), null, Modifier.size(16.dp), tint = colors.contentWarning)
            ProjectActivityKind.Thinking -> CoderSpinner(size = 14.dp)
            else -> {}
        }
        val unread = if (row.chats == null && row.activity.kind == ProjectActivityKind.Unread) row.activity.count else row.unread
        if (unread > 0) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(unread.toString(), style = type.listTitle)
            Box(Modifier.size(8.dp).background(colors.contentLink, CircleShape))
        }
    }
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

@Composable
private fun ProjectMetadata(row: ProjectRow, now: Instant) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    @Composable
    fun part(text: String, mark: (@Composable () -> Unit)? = null) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            mark?.invoke()
            Text(text, style = type.caption, color = colors.contentSecondary)
        }
    }
    FlowRow(Modifier.padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        part(activityLabel(row.activity), when (row.activity.kind) {
            ProjectActivityKind.NeedsAttention -> {
                { Icon(painterResource(R.drawable.ic_needs_you), null, Modifier.size(14.dp), tint = colors.contentWarning) }
            }
            ProjectActivityKind.Thinking -> { { CoderSpinner(size = 12.dp) } }
            ProjectActivityKind.Unread -> { { Box(Modifier.size(6.dp).background(colors.contentLink, CircleShape)) } }
            else -> null
        })
        membersText(row.project)?.let {
            part(it) {
                Icon(painterResource(if (row.project.ownerOnly) R.drawable.ic_lock else R.drawable.ic_shared),
                    null, Modifier.size(12.dp), tint = colors.contentSecondary)
            }
        }
        row.lastActivityAt?.let { part(relativeTime(it, now)) }
    }
}

// One summaries load, shared by the pull to refresh and the Retry buttons.
private fun CoroutineScope.loadPins(pins: ProjectPins?) = launch {
    try {
        pins?.load()
    } catch (e: CancellationException) {
        throw e
    }
}
