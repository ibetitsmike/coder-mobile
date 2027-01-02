package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.LinkedAutomations
import com.coder.agents.chats.ChatCost
import com.coder.agents.chats.ChatCosts
import com.coder.agents.chats.ChatFeed
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ProjectInstructionsDrafts
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.ownPins
import com.coder.agents.conversation.formatCostMicros
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

// Screen 16, one project (docs/06 section 7.5): the project header, a
// "New Chat in Project" button and the project's pinned and unpinned chats.
// The project is read out of the projects list, never fetched alone. The
// chat list sends q=archived:false with project_id (queries/chats.ts:1398-1423),
// so it shows other members' chats too, and the viewer's own pins lead.
@Composable
internal fun ProjectPage(
    host: String,
    source: ChatSource,
    actions: ChatActionState,
    pins: ProjectPins?,
    projects: List<ChatProject>?,
    projectError: Boolean,
    refreshProjects: () -> Unit,
    // Its query has the text of [search] after a short wait.
    feed: ChatFeed?,
    search: PageSearch,
    instructionsDrafts: ProjectInstructionsDrafts,
    // Null where the deployment has none.
    automations: LinkedAutomations?,
    onOpenAutomation: (AutomationRef) -> Unit,
    onChat: (String) -> Unit,
    onNewChat: (ChatProject) -> Unit,
    onEdit: (ChatProject) -> Unit,
    onDelete: (ChatProject) -> Unit,
    // Invalidates the shared skill directory after any skills change.
    onSkillsChanged: suspend () -> Unit = {},
    onBack: () -> Unit,
    beside: Boolean = false,
    /** In a wide window, whether Back leads to something else that is open. */
    covers: Boolean = false,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val project = projects?.firstOrNull { it.id == feed?.query?.projectId }
    val snackbar = remember { SnackbarHostState() }
    var menu by remember { mutableStateOf(false) }
    val now = rememberNow(30_000)
    val setup = project?.let { rememberProjectSetup(source, it, onSkillsChanged, refreshProjects) }
    var setupScreen by rememberSaveable(feed?.query?.projectId) { mutableStateOf<SetupScreen?>(null) }
    setupScreen?.takeIf { setup != null }?.let { screen ->
        ProjectSetupScreen(screen, setup!!, instructionsDrafts) { setupScreen = null }
        return
    }
    BackHandler(onBack = onBack)
    // Not on the pages above, which can hold text that is not saved.
    BackKeys(onBack.takeIf { covers })
    Column(Modifier.fillMaxSize().screenInsets()) {
        if (project != null && search.open) PageHeader(R.string.projects_title, search)
        else Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            PaneBackButton(beside, onBack)
            Text(project?.name.orEmpty(), Modifier.weight(1f), style = type.barTitle,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (project != null) IconButton(onClick = { search.onOpen(true) }) {
                Icon(painterResource(R.drawable.ic_search), stringResource(search.placeholder))
            }
            if (project != null && (project.update || project.delete || pins?.canPin == true)) {
                Box {
                    IconButton(onClick = { menu = true }) {
                        Icon(painterResource(R.drawable.ic_more), stringResource(R.string.projects_actions))
                    }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        if (project.update) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.projects_edit), style = type.body) },
                                leadingIcon = { Icon(painterResource(R.drawable.ic_queue_edit), null, Modifier.size(20.dp)) },
                                onClick = {
                                    menu = false
                                    onEdit(project)
                                })
                        }
                        val pinState = pins?.takeIf { it.canPin }
                        if (pinState != null) {
                            val pinned = pinState.isPinned(project.id)
                            val failureText = stringResource(
                                if (pinned) R.string.projects_unpin_failed else R.string.projects_pin_failed)
                            DropdownMenuItem(
                                text = { Text(stringResource(if (pinned) R.string.projects_unpin else R.string.projects_pin), style = type.body) },
                                leadingIcon = {
                                    Icon(painterResource(if (pinned) R.drawable.ic_action_unpin else R.drawable.ic_action_pin),
                                        null, Modifier.size(20.dp))
                                },
                                onClick = {
                                    menu = false
                                    scope.launch {
                                        try {
                                            if (pinned) pinState.unpin(project) else pinState.pin(project)
                                        } catch (e: CancellationException) {
                                            throw e
                                        } catch (_: Exception) {
                                            snackbar.showSnackbar(failureText)
                                        }
                                    }
                                })
                        }
                        if (project.delete) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.projects_delete), style = type.body,
                                    color = colors.contentDestructive) },
                                leadingIcon = {
                                    Icon(painterResource(R.drawable.ic_trash), null, Modifier.size(20.dp),
                                        tint = colors.contentDestructive)
                                },
                                onClick = {
                                    menu = false
                                    onDelete(project)
                                })
                        }
                    }
                }
            }
        }
        Box(Modifier.weight(1f)) {
            when {
                projectError && projects == null -> Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.projects_page_failed), style = type.body)
                    TextButton(onClick = refreshProjects) { Text(stringResource(R.string.chat_retry)) }
                }
                projects == null || feed == null -> Column(Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                    CoderSpinner()
                    Text(stringResource(R.string.projects_page_loading), Modifier.padding(top = 12.dp), style = type.body)
                }
                project == null || setup == null -> Text(stringResource(R.string.projects_page_not_found),
                    Modifier.fillMaxSize().wrapContentSize(Alignment.Center), style = type.listTitle)
                else -> Page(host, project, source, actions, feed, search.text, now, automations, onOpenAutomation, onChat, onNewChat, setup,
                    onSetup = { setupScreen = it })
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding())
        }
    }
}

@Composable
private fun Page(
    host: String,
    project: ChatProject,
    source: ChatSource,
    actions: ChatActionState,
    feed: ChatFeed,
    search: String,
    now: Instant,
    automations: LinkedAutomations?,
    onOpenAutomation: (AutomationRef) -> Unit,
    onChat: (String) -> Unit,
    onNewChat: (ChatProject) -> Unit,
    setup: ProjectSetupModels,
    onSetup: (SetupScreen) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val searching = search.isNotBlank()
    // While the user types, the feed still has the rows of the text before.
    val current = feed.query.search == search || !searching && feed.query.search.isBlank()
    val rows = feed.rows.takeIf { current }
    val failed = feed.failed && current
    val online by source.online.collectAsState()
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, automations, project.id, project.organization, online) {
        lifecycle.repeatOnStart { automations?.load(project) }
    }
    val pinned = remember(rows, source.userId) { rows.orEmpty().ownPins(source.userId) }
    val chats = remember(rows, pinned) {
        val pins = pinned.map { it.id }.toSet()
        rows.orEmpty().filter { it.id !in pins }
    }
    // The chat rows carry a cost badge only where the deployment prices chats.
    var showsCost by remember { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(source) {
        try {
            showsCost = source.showsCost()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            showsCost = false
        }
    }
    val costs = remember { ChatCosts(source::chatCost) }
    val padding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)
    if (searching) {
        // The server has the say, but a chat that was archived or moved since is not in the project any more.
        val found = rows?.filter { !it.archived && it.projectId == project.id }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
            item(key = "chats-label") { CardLabel(stringResource(R.string.projects_chats_title)) }
            when {
                found == null && !online -> item(key = "chats-offline") { ChatsError(stringResource(R.string.offline_list), feed) }
                found == null && failed -> item(key = "chats-error") { ChatsError(feed, host) }
                found == null -> item(key = "chats-loading") { ChatPlaceholders() }
                found.isEmpty() && !failed -> item(key = "chats-empty") {
                    Column(Modifier.fillMaxWidth().padding(vertical = 40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.chat_no_matches), style = type.body)
                        if (feed.query.searchesText) Text(stringResource(R.string.chat_search_recent), Modifier.padding(top = 8.dp),
                            style = type.caption, color = colors.contentSecondary, textAlign = TextAlign.Center)
                    }
                }
                else -> chatItems(found, now, showsCost == true, costs, actions, onChat)
            }
            if (failed && found != null) item(key = "chats-error-late") { ChatsError(feed, host) }
            if (feed.query.cut(rows?.size ?: 0)) item(key = "first-results") {
                Text(stringResource(R.string.chat_search_first), Modifier.fillMaxWidth().padding(16.dp),
                    style = type.caption, color = colors.contentSecondary, textAlign = TextAlign.Center)
            }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
        item(key = "header") {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconTile(project.name, project.icon, size = 52.dp)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(project.name, style = type.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        // A count of loaded rows would claim a total while more
                        // pages exist, so it waits for the last page.
                        val count = rows?.size?.takeIf { feed.nextOffset == null }
                        if (count != null) {
                            Text(pluralStringResource(R.plurals.projects_page_chats_count, count, count).uppercase(), style = type.label, color = colors.contentSecondary)
                        }
                    }
                }
                if (project.description.isNotBlank()) {
                    Text(project.description, style = type.bodySmall, color = colors.contentSecondary)
                }
                Button(onClick = { onNewChat(project) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.surfaceInvert, contentColor = colors.contentInvert)) {
                    Icon(painterResource(R.drawable.ic_queue_edit), null, Modifier.size(18.dp))
                    Text(stringResource(R.string.projects_page_new_chat), Modifier.padding(start = 8.dp), style = type.button)
                }
            }
        }
        item(key = "setup") {
            Column {
                CardLabel(stringResource(R.string.project_setup))
                ProjectSetupCard(setup, onSetup)
            }
        }
        if (automations != null && linkedAutomationsVisible(automations.rows, automations.failed)) item(key = "automations") {
            Column {
                CardLabel(stringResource(R.string.automations_title))
                SettingsGroup {
                    automations.rows.orEmpty().forEachIndexed { index, automation ->
                        if (index > 0) HorizontalDivider(color = colors.borderDefault)
                        SetupRow(automation.kind.icon, automation.name,
                            value = if (automation.enabled) null else stringResource(R.string.automations_paused),
                            valueColor = colors.contentWarning) { onOpenAutomation(automation.ref) }
                    }
                    if (automations.failed) AutomationsFailed(automations.loading) { scope.launch { automations.load(project) } }
                }
            }
        }
        if (pinned.isNotEmpty()) {
            item(key = "pinned-label") { CardLabel(stringResource(R.string.projects_pinned)) }
            chatItems(pinned, now, showsCost == true, costs, actions, onChat)
        }
        item(key = "chats-label") { CardLabel(stringResource(R.string.projects_chats_title)) }
        when {
            rows == null && failed -> item(key = "chats-error") { ChatsError(feed, host) }
            rows == null -> item(key = "chats-loading") { ChatPlaceholders() }
            chats.isEmpty() && !failed -> item(key = "chats-empty") {
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                    .background(colors.surfaceSecondary).border(1.dp, colors.borderDefault, RoundedCornerShape(14.dp))) {
                    Text(stringResource(R.string.projects_chats_empty), Modifier.padding(16.dp),
                        style = type.bodySmall, color = colors.contentSecondary)
                }
            }
            else -> chatItems(chats, now, showsCost == true, costs, actions, onChat)
        }
        if (failed && rows != null) item(key = "chats-error-late") { ChatsError(feed, host) }
        if (rows != null && feed.nextOffset != null && !failed && !feed.refreshing) {
            item(key = "more") {
                LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
            }
        }
    }
}

// One lazy item per chat, the list's grouped card rows (AgentsScreen).
private fun LazyListScope.chatItems(
    rows: List<ChatSummary>,
    now: Instant,
    showsCost: Boolean,
    costs: ChatCosts,
    actions: ChatActionState,
    onChat: (String) -> Unit,
) {
    itemsIndexed(rows, key = { _, row -> row.id }) { index, row ->
        ChatCardRow(index, rows.size, pane = false) {
            val badge = if (showsCost) rowCost(costs, row) else null
            ChatItem(row, now, onChat, actions, expansion = null, pane = false, selectedId = null,
                cost = badge?.first, costNote = badge?.second, listRow = false)
        }
    }
}

// The cost badge of a row (ProjectChatCost): the formatted total and, when
// some requests were unpriced, the note that says the cost may be
// underreported (ChatCostTooltip).
@Composable
private fun rowCost(costs: ChatCosts, row: ChatSummary): Pair<String, String?>? {
    val entry = costs.entry(row.parentId ?: row.id)
    val idleSince = row.updatedAt.takeUnless { row.status.working }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, entry, idleSince) {
        lifecycle.repeatOnStart { entry.load(idleSince) }
    }
    val cost = entry.cost ?: return null
    return formatCostMicros(cost.totalCostMicros) to unpricedNote(cost)
}

@Composable
internal fun unpricedNote(cost: ChatCost): String? = when {
    cost.unpricedRequestCount == 1L -> stringResource(R.string.projects_cost_unpriced_one)
    cost.unpricedRequestCount > 1L -> stringResource(R.string.projects_cost_unpriced_many, cost.unpricedRequestCount)
    else -> null
}

@Composable
private fun ChatsError(feed: ChatFeed, host: String) = ChatsError(
    if (feed.failure?.deploymentUnreachable == true) stringResource(R.string.unreachable, host) else stringResource(R.string.chat_load_failed), feed)

@Composable
private fun ChatsError(message: String, feed: ChatFeed) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(message, style = type.bodySmall, color = colors.contentSecondary)
        TextButton(onClick = { feed.refresh() }) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun CardLabel(text: String) {
    Text(text.uppercase(), style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
        modifier = Modifier.padding(start = 12.dp, top = 18.dp, bottom = 8.dp).semantics { heading() })
}

@Composable
private fun ChatPlaceholders() {
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
        .background(colors.surfaceSecondary).border(1.dp, colors.borderDefault, RoundedCornerShape(14.dp))) {
        repeat(3) { index ->
            if (index > 0) HorizontalDivider(Modifier.padding(start = 54.dp, end = 16.dp),
                thickness = Dp.Hairline, color = colors.borderDefault)
            Box(Modifier.padding(vertical = 4.dp).fillMaxWidth().heightIn(min = 64.dp)
                .background(colors.surfaceSecondary, RoundedCornerShape(0.dp)))
        }
    }
}
