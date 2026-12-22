package com.coder.agents.ui

import android.content.ActivityNotFoundException
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WorkspaceScreen(
    controller: WorkspaceController,
    detail: WorkspaceDetailFeed,
    list: LazyListState,
    host: String,
    onExpired: () -> Unit,
    onChat: (String) -> Unit,
    openDashboard: (HttpUrl) -> Unit,
    initialActions: String? = null,
    initialDetail: String? = null,
    initialDelete: Boolean = false,
    initialLogs: String? = null,
    initialPorts: String? = null,
    // A workspace another section opens, which the loaded rows may not hold.
    requested: String? = null,
    onRequested: () -> Unit = {},
    initialFiltering: Boolean = false,
) {
    val origin = LocalImageOrigin.current
    val icons = remember(origin) { DeploymentIcons(origin) }
    val feed = controller.feed
    val page = feed.page
    val query = controller.query
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val resources = LocalResources.current
    val colors = CoderTheme.colors
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var selected by rememberSaveable { mutableStateOf(initialActions) }
    var detailId by rememberSaveable { mutableStateOf(initialDetail) }
    // The open workspace when the loaded rows may not hold it.
    var linked by retain { mutableStateOf<Workspace?>(null) }
    if (requested != null) LaunchedEffect(requested) {
        try {
            linked = if (page?.rows.orEmpty().any { it.id == requested }) null else detail.find(requested)
            detailId = requested
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.ws_open_failed)) }
        }
        onRequested()
    }
    var filtering by rememberSaveable { mutableStateOf(initialFiltering) }
    var now by remember { mutableStateOf(Instant.now()) }
    fun apply(next: WorkspaceQuery) {
        if (next != query) {
            list.requestScrollToItem(0)
            controller.apply(next)
        }
    }
    fun reset() {
        controller.search = ""
        apply(WorkspaceQuery())
    }
    LaunchedEffect(controller.search, query) {
        if (controller.search != query.search) {
            if (controller.search.isNotBlank()) delay(500)
            apply(query.copy(search = controller.search))
        }
    }
    LaunchedEffect(lifecycle, feed) {
        try {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                launch {
                    while (true) {
                        now = Instant.now()
                        delay(60_000)
                    }
                }
                feed.run {
                    val visible = list.layoutInfo.visibleItemsInfo.mapNotNull { it.key as? String }
                    detailId ?: selected ?: feed.page?.rows?.firstOrNull { it.build.active && it.id in visible }?.id ?: visible.firstOrNull()
                }
            }
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    fun dashboard(row: Workspace?, version: String? = null) {
        try {
            openDashboard(controller.builds.requests.dashboard(row, version))
        } catch (_: ActivityNotFoundException) {
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.browser_required)) }
        } catch (_: IllegalArgumentException) {
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.chat_load_failed)) }
        }
    }
    controller.failure?.let { failure ->
        fun dismiss() = controller.dismiss(failure)
        // The form opens on the workspace's page, so closing it lands there.
        fun openForm(version: String?) {
            dismiss()
            selected = null
            detailId = failure.row.id
            controller.openParameters(failure.row, version)
        }
        when (val error = failure.error) {
            is ParametersRequired -> return@let ParametersRequiredDialog(error, { openForm(error.version) }, ::dismiss)
            is EphemeralParameters -> return@let EphemeralParametersDialog(error, { openForm(null) }, dismiss = ::dismiss, proceed = {
                dismiss()
                controller.submit(failure.row, error.action, asked = true)
            })
        }
        LaunchedEffect(failure) {
            when (val error = failure.error) {
                is SessionExpired -> onExpired()
                else -> snackbar.showSnackbar((error as? HttpFailure)?.apiMessage
                    ?: resources.getString(failure.message, failure.row.name))
            }
            controller.dismiss(failure)
        }
    }
    controller.extended?.let { workspace ->
        LaunchedEffect(workspace) {
            controller.extended = null
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.ws_schedule_extended, workspace.name)) }
        }
    }
    val rows = page?.rows.orEmpty()
    LaunchedEffect(page, query) { controller.recordTally(page) }
    val error = feed.failure
    val filtered = query != WorkspaceQuery()
    val listed = detailId?.let { id -> rows.firstOrNull { it.id == id } }
    // Stopping a workspace drops it from a list of running ones. Its page stays.
    if (filtered && listed != null) LaunchedEffect(listed) { linked = listed }
    if (page != null && listed == null) detailId?.let { id ->
        LaunchedEffect(lifecycle, id) {
            lifecycle.repeatOnStart(onExpired) {
                // Only the list knows the chat.
                detail.follow(id) { row -> linked = row?.copy(chatId = linked?.takeIf { it.id == id }?.chatId) }
            }
        }
    }
    controller.terminal?.let { host ->
        val workspace = (rows + listOfNotNull(linked)).firstOrNull { row -> row.agents.any { it.id == host.agentId } }
        val agent = workspace?.agents?.first { it.id == host.agentId }
        LaunchedEffect(lifecycle, host) { lifecycle.repeatOnStart(onExpired) { detail.loadHost() } }
        TerminalPage(host, agent?.lifecycle, agent?.let { detail.forwardHost(workspace, it) }, controller::closeTerminal, onExpired)
        return
    }
    val row = listed ?: linked?.takeIf { it.id == detailId }
    if (detailId != null && page != null && row == null) LaunchedEffect(detailId) { detailId = null; controller.closeParameters() }
    if (row != null) {
        Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            WorkspaceActions(controller, detail, detail.current(row), now, icons.image(row.templateIcon), onExpired, onChat,
                dashboard = { dashboard(row, it) }, dismiss = { detailId = null }, asPage = true,
                initialLogs = initialLogs, initialPorts = initialPorts)
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
        }
        return
    }
    val title = stringResource(R.string.ws_actions)
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = 44.dp)))) {
        SearchField(controller.search, { controller.search = it }, stringResource(R.string.ws_search),
            Modifier.padding(horizontal = 16.dp).padding(top = 8.dp)) {
            IconButton(onClick = { filtering = true }) {
                Icon(painterResource(R.drawable.ic_filter), stringResource(R.string.ws_filter),
                    tint = if (query != WorkspaceQuery(search = query.search)) colors.contentLink else colors.contentSecondary)
            }
        }
        if (error != null) WorkspaceError(error, host, queryValidationMessage(error), feed::refresh)
        PullToRefreshBox(feed.refreshing, onRefresh = feed::pull, modifier = Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy((-1).dp)) {
                item {
                    ListHeading(stringResource(R.string.workspaces_title), query.value)
                    WorkspaceChips(controller) { chip ->
                        apply(controller.query.copy(status = chip.status))
                    }
                }
                if (page == null && error == null) items(4) {
                    Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp).fillMaxWidth().height(64.dp)
                        .background(colors.surfaceSecondary, RoundedCornerShape(8.dp)))
                }
                if (page != null && rows.isEmpty() && feed.nextOffset == null && error == null) item {
                    Column(Modifier.fillParentMaxWidth().padding(vertical = 48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        if (filtered) {
                            Text(stringResource(R.string.new_chat_workspace_empty), style = CoderTheme.type.body)
                            TextButton(onClick = ::reset) { Text(stringResource(R.string.chat_clear)) }
                        } else {
                            Text(stringResource(R.string.ws_none), style = CoderTheme.type.body)
                            OutlinedButton(onClick = { dashboard(null) }) { Text(stringResource(R.string.ws_dashboard)) }
                        }
                    }
                }
                itemsIndexed(rows, key = { _, row -> row.id }) { index, row ->
                    val top = if (index == 0) 8.dp else 0.dp
                    val bottom = if (index == rows.lastIndex) 8.dp else 0.dp
                    val caption = when {
                        row.dormant -> R.string.ws_dormant
                        row.outdated -> R.string.ws_filter_outdated
                        row.chatId != null -> R.string.ws_agent
                        else -> null
                    }
                    val modifier = Modifier.padding(horizontal = 16.dp).alpha(if (error == null) 1f else 0.6f)
                        .border(1.dp, colors.borderDefault, RoundedCornerShape(top, top, bottom, bottom))
                        .background(if (selected == row.id) colors.surfaceSelected else colors.surfacePrimary)
                        .combinedClickable(enabled = error == null, onClick = { detailId = row.id },
                            onLongClick = { selected = row.id }, onLongClickLabel = title)
                    val content = row.rowData(controller.userId, icons.image(row.templateIcon),
                        caption?.let { stringResource(it) }, caption == R.string.ws_filter_outdated)
                    LiveRow(content, modifier) { WorkspaceRow(it, now) }
                }
                if (feed.nextOffset != null && error == null && !feed.loading) item {
                    LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                    Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
                }
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
        }
    }
    controller.requestedLog?.let { row ->
        BuildLog(controller.builds, row, now, onExpired) { controller.requestedLog = null }
    }
    if (filtering) {
        LaunchedEffect(lifecycle) { lifecycle.repeatOnStart(onExpired) { controller.loadChoices() } }
        WorkspaceFilterSheet(query, controller.choices, page?.total, loading = page == null && error == null, ::apply,
            reset = if (filtered || controller.search.isNotBlank()) ::reset else null) { filtering = false }
    }
    if (selected != null && page != null) {
        val row = rows.firstOrNull { it.id == selected }
        if (row == null || error != null) LaunchedEffect(selected) { selected = null }
        else WorkspaceActions(controller, null, row, now, icons.image(row.templateIcon), onExpired, onChat,
            dashboard = { dashboard(row, it) }, dismiss = { selected = null }, initialDelete = initialDelete)
    }
}

// The chips are a view of the query's status token: selecting one sends the
// status with the list request, so the chip and the sheet cannot disagree.
@Composable
private fun WorkspaceChips(controller: WorkspaceController, onSelect: (WorkspaceFilter) -> Unit) {
    val selected = WorkspaceFilter.entries.firstOrNull { it.status == controller.query.status }
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 8.dp).horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        WorkspaceFilter.entries.forEach { filter ->
            val name = stringResource(when (filter) {
                WorkspaceFilter.All -> R.string.toolbar_filter_all
                WorkspaceFilter.Running -> R.string.conversation_running
                WorkspaceFilter.Stopped -> R.string.workspace_status_stopped
                WorkspaceFilter.Failed -> R.string.workspace_status_failed
            })
            val count = controller.chipCount(filter)
            AgentChip(if (count == null) name else stringResource(R.string.ws_count, name, count),
                selected == filter, onClick = { onSelect(filter) })
        }
    }
}

// What is wrong with an invalid `q` (docs/08 section 1.1).
internal fun queryValidationMessage(error: Exception): String? = (error as? HttpFailure)?.takeIf { it.status == 400 }
    ?.let { failure -> failure.fields.values.filter { it.isNotBlank() }.joinToString("\n").ifEmpty { failure.detail } }
