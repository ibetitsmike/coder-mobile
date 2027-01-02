package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.widget.Toast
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
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.auth.HttpFailure
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl

// What the Workspaces section has open. The delete dialog, startup logs, ports,
// sharing and schedule belong to one workspace, so they close when it does.
@Stable
internal class WorkspaceSelection(actions: String? = null, page: String? = null, deleting: Boolean = false,
    logs: String? = null, ports: String? = null, filtering: Boolean = false, sharing: SharingAccess? = null,
    schedule: Boolean = false) {
    private var actionsId by mutableStateOf(actions)
    private var pageId by mutableStateOf(page)
    var actions: String?
        get() = actionsId
        set(value) {
            if (value != actionsId) closeDetails()
            actionsId = value
        }
    var page: String?
        get() = pageId
        set(value) {
            if (value != pageId) closeDetails()
            pageId = value
        }
    var deleting by mutableStateOf(deleting)
    // The agents whose startup logs and ports show.
    var logs by mutableStateOf(logs)
    var ports by mutableStateOf(ports)
    var filtering by mutableStateOf(filtering)
    var sharing by mutableStateOf(sharing)
    var schedule by mutableStateOf(schedule)

    private fun closeDetails() {
        deleting = false
        logs = null
        ports = null
        sharing = null
        schedule = false
    }

    companion object {
        val saver = listSaver<WorkspaceSelection, Any?>(
            save = { listOf(it.actions, it.page, it.deleting, it.logs, it.ports, it.filtering, it.sharing, it.schedule) },
            restore = { WorkspaceSelection(it[0] as String?, it[1] as String?, it[2] as Boolean, it[3] as String?,
                it[4] as String?, it[5] as Boolean, it[6] as SharingAccess?, it[7] as Boolean) },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WorkspaceScreen(
    controller: WorkspaceController,
    detail: WorkspaceDetailFeed,
    list: LazyListState,
    host: String,
    width: Dp,
    onChat: (String) -> Unit,
    openDashboard: (HttpUrl) -> Unit,
    // A workspace another section opens, which the loaded rows may not hold.
    requested: String? = null,
    onRequested: () -> Unit = {},
    /** Opens New chat with the workspace. Null hides the action. */
    onAttach: ((Workspace) -> Unit)? = null,
    /** Asks an agent about a failed build. Null hides the button. */
    onDebug: ((String) -> Unit)? = null,
    creator: WorkspaceCreator? = null,
    onCreate: () -> Unit = { creator?.show() },
    selection: WorkspaceSelection = rememberSaveable(saver = WorkspaceSelection.saver) { WorkspaceSelection() },
    // The open workspace when the loaded rows may not hold it.
    linkedRow: MutableState<Workspace?> = retain { mutableStateOf(null) },
    signedIn: SignedIn? = null,
    /** A row or its menu opens a page, which replaces what the right side shows. */
    onTake: (Workspace) -> Unit = {},
    /** The form made a workspace, whose page shows now. */
    onMade: () -> Unit = {},
    /** Whether Back from the page leads to something else that is open. */
    covers: Boolean = false,
    /** Whether the column has the button for that, so that the page needs none. */
    columnBack: Boolean = false,
) {
    val listAlone = LocalListAlone.current
    val ownList = LocalPlaceList.current?.content == null
    val context = LocalContext.current
    val icons = LocalProjectIcons.current
    val feed = controller.feed
    val online by detail.online.collectAsState()
    LaunchedEffect(feed, signedIn) {
        signedIn?.copiesReopened?.drop(1)?.collect { feed.refresh() }
    }
    val page = feed.page
    val query = controller.query
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val resources = LocalResources.current
    val colors = CoderTheme.colors
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var linked by linkedRow
    if (requested != null && !listAlone) LaunchedEffect(requested) {
        try {
            linked = if (page?.rows.orEmpty().any { it.id == requested }) null else detail.find(requested)
            creator?.close()
            selection.actions = null
            selection.filtering = false
            selection.page = requested
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // The chat that asked for it comes back at once and takes this snackbar away.
            if (covers) Toast.makeText(context, R.string.ws_open_failed, Toast.LENGTH_LONG).show()
            else scope.launch { snackbar.showSnackbar(resources.getString(R.string.ws_open_failed)) }
        }
        onRequested()
    }
    val now = rememberNow()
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
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            feed.run {
                val visible = list.layoutInfo.visibleItemsInfo.mapNotNull { it.key as? String }
                selection.page ?: selection.actions ?: feed.page?.rows?.firstOrNull { it.build.active && it.id in visible }?.id ?: visible.firstOrNull()
            }
        }
    }
    if (creator != null) LaunchedEffect(lifecycle, creator, online) {
        if (online) lifecycle.repeatOnStart { creator.templates.refresh() }
    }
    fun visit(page: BuildRequests.() -> HttpUrl) {
        try {
            openDashboard(controller.builds.requests.page())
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
            selection.actions = null
            onTake(failure.row)
            selection.page = failure.row.id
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
            snackbar.showSnackbar((failure.error as? HttpFailure)?.apiMessage
                ?: resources.getString(failure.message, failure.row.name))
            controller.dismiss(failure)
        }
    }
    controller.extended?.let { workspace ->
        LaunchedEffect(workspace) {
            controller.extended = null
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.ws_schedule_extended, workspace.name)) }
        }
    }
    controller.scheduled?.let { workspace ->
        LaunchedEffect(workspace) {
            controller.scheduled = null
            scope.launch { snackbar.showSnackbar(resources.getString(R.string.ws_schedule_saved, workspace.name)) }
        }
    }
    controller.batch.finished?.let { result ->
        LaunchedEffect(result) {
            controller.batch.finished = null
            scope.launch { snackbar.showSnackbar(resources.getQuantityString(result.action.finishedText, result.total, result.total)) }
        }
    }
    val rows = page?.rows.orEmpty()
    val batch = controller.batch
    LaunchedEffect(page, query) {
        controller.recordTally(page)
        batch.listChanged()
    }
    val error = feed.failure
    val offline = !online
    val offlineList = offline && query != WorkspaceQuery()
    // The feed does not poll after a failure.
    LaunchedEffect(feed, online) { if (!online || feed.failure != null) feed.refresh() }
    val filtered = query != WorkspaceQuery()
    val creates = creator?.templates?.creates == true && online
    val none = page != null && rows.isEmpty() && feed.nextOffset == null && error == null
    val empty = none && !filtered
    val listed = selection.page?.let { id -> rows.firstOrNull { it.id == id } }
    // A search, a filter or a stop can drop the open workspace from the list. Its page stays.
    if (listed != null) LaunchedEffect(listed) { linked = listed }
    if (page != null && listed == null) selection.page?.let { id ->
        LaunchedEffect(lifecycle, id) {
            lifecycle.repeatOnStart {
                // Only the list knows the chat.
                detail.follow(id) { row -> linked = row?.copy(chatId = linked?.takeIf { it.id == id }?.chatId) }
            }
        }
    }
    // The form comes before a terminal that still runs, which shows again when the form closes.
    val form = creator?.takeIf { it.shown && !listAlone }
    val files = controller.files?.takeUnless { listAlone || form != null }
    val terminal = controller.terminal?.takeUnless { listAlone || form != null || files != null }
    val wholePage: Any? = form ?: files ?: terminal
    val whole = takesWholeRoom(wholePage)
    if (wholePage != null) LaunchedEffect(wholePage) {
        selection.actions = null
        selection.filtering = false
    }
    val row = listed ?: linked?.takeIf { it.id == selection.page }
    if (wholePage == null && selection.page != null && page != null && row == null) LaunchedEffect(selection.page) { selection.page = null; controller.closeParameters() }
    // The server refuses this workspace's page, so the list stays and says why.
    var unavailable by rememberSaveable { mutableStateOf(false) }
    if (wholePage == null && row?.templateLoaded == false) LaunchedEffect(row.id) {
        selection.page = null
        controller.closeParameters()
        unavailable = true
    }
    val shown = row?.takeIf { it.templateLoaded && !listAlone }
    val title = stringResource(R.string.ws_actions)
    val grouped = !batch.selecting && query.status == null
    val workspaceGroups = if (grouped) WorkspaceGroupKind.entries.map { group ->
        group to rows.filter { workspaceGroup(it) == group }
    } else emptyList()
    var searchOpen by rememberSaveable { mutableStateOf(controller.search.isNotEmpty()) }
    @Composable
    fun workspaceSelectionButton() {
        IconButton(onClick = { batch.begin() }, enabled = rows.isNotEmpty() && error == null) {
            Icon(painterResource(R.drawable.ic_select), stringResource(R.string.batch_select_workspaces), tint = colors.contentSecondary)
        }
    }
    @Composable
    fun workspaceListRow(row: Workspace, index: Int, count: Int, narrow: Boolean) {
        val top = if (index == 0) 8.dp else 0.dp
        val bottom = if (index == count - 1) 8.dp else 0.dp
        val caption = when {
            row.dormant -> R.string.ws_dormant
            row.outdated -> R.string.ws_filter_outdated
            row.chatId != null -> R.string.ws_agent
            else -> null
        }
        val shape = RoundedCornerShape(top, top, bottom, bottom)
        val current = shown?.id == row.id && !batch.selecting
        val marked = current || selection.actions == row.id || batch.selecting && row in batch
        val modifier = Modifier.padding(horizontal = 16.dp).alpha(if (error == null || offline) 1f else 0.6f)
            .border(1.dp, colors.borderDefault, shape)
            .background(if (marked) colors.surfaceSelected else colors.surfacePrimary, shape)
        val content = row.rowData(controller.userId, icons?.image(row.templateIcon),
            caption?.let { stringResource(it) }, caption == R.string.ws_filter_outdated, stale = offline || feed.stale)
        if (batch.selecting) BatchRow(batch, row, content, now, enabled = error == null, narrow, modifier)
        else LiveRow(content, modifier.semantics { if (current) selected = true }.combinedClickable(enabled = error == null || offline, onClick = { onTake(row); selection.page = row.id },
            onLongClick = if (error == null && row.templateLoaded) ({ selection.actions = row.id }) else null, onLongClickLabel = title)) { WorkspaceRow(it, now, narrow = narrow) }
    }
    AgentPanes(width, wholePage != null || shown != null, whole = whole, list = {
        BoxWithConstraints(Modifier.fillMaxSize().pageInsets()) {
            val narrow = maxWidth < narrowWorkspaceRow
            Column(Modifier.fillMaxSize()) {
                if (batch.selecting) BatchHeader(batch)
                else {
                    PageHeader(
                        title = R.string.workspaces_title,
                        search = PageSearch(
                            text = controller.search,
                            onText = { controller.search = it },
                            placeholder = R.string.ws_search,
                            open = searchOpen,
                            onOpen = { searchOpen = it },
                            trailing = { workspaceSelectionButton() },
                        ),
                        filter = PageFilter(
                            label = R.string.page_filter_workspaces,
                            active = query != WorkspaceQuery(search = query.search),
                            onOpen = { selection.filtering = true },
                        ),
                    )
                }
                if (offline && page != null) {
                    Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                        OfflineLine(feed.confirmedAt, Modifier.weight(1f))
                        TextButton(onClick = feed::refresh) { Text(stringResource(R.string.chat_retry)) }
                    }
                } else if (error != null) WorkspaceError(error, if (offlineList) null else host,
                    if (offlineList) stringResource(R.string.offline_list) else queryValidationMessage(error), feed::refresh)
                if (offline) signedIn?.let { LockedCopies(it, Modifier.padding(horizontal = 20.dp)) }
                PullToRefreshBox(feed.refreshing, onRefresh = feed::pull, modifier = Modifier.fillMaxWidth().weight(1f)) {
                    LazyColumn(Modifier.fillMaxSize(), state = list,
                        contentPadding = PaddingValues(bottom = if (creates && !batch.selecting && !empty) 88.dp else 16.dp),
                        verticalArrangement = Arrangement.spacedBy((-1).dp)) {
                        if (!grouped) item {
                            if (batch.selecting) BatchSummaryCard(batch)
                            else WorkspaceChips(controller) { chip ->
                                apply(controller.query.copy(status = chip.status))
                            }
                        }
                        if (page == null && error == null) items(4) {
                            Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp).fillMaxWidth().height(64.dp)
                                .background(colors.surfaceSecondary, RoundedCornerShape(8.dp)))
                        }
                        if (none) item {
                            Column(Modifier.fillParentMaxWidth().padding(vertical = 48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                if (filtered) {
                                    Text(stringResource(R.string.new_chat_workspace_empty), style = CoderTheme.type.body)
                                    TextButton(onClick = ::reset) { Text(stringResource(R.string.chat_clear)) }
                                } else {
                                    val denied = creator?.templates?.denied == true
                                    Text(stringResource(if (denied) R.string.ws_create_denied else R.string.ws_create), style = CoderTheme.type.listTitle)
                                    Text(stringResource(when {
                                        denied -> R.string.ws_create_denied_body
                                        creator?.templates?.all?.isEmpty() == true -> R.string.ws_create_no_templates
                                        else -> R.string.ws_create_body
                                    }), Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
                                        style = CoderTheme.type.bodySmall, color = colors.contentSecondary, textAlign = TextAlign.Center)
                                    if (creates) OutlinedButton(onClick = onCreate) { Text(stringResource(R.string.create_title)) }
                                    else if (!denied) OutlinedButton(onClick = { visit { templates() } }) { Text(stringResource(R.string.ws_dashboard)) }
                                }
                            }
                        }
                        if (grouped) {
                            for ((group, groupRows) in workspaceGroups) {
                                if (groupRows.isEmpty()) continue
                                item(key = "heading-${group.name}") {
                                    Text(stringResource(group.heading),
                                        Modifier.padding(horizontal = 16.dp).padding(start = 12.dp, top = 18.dp, bottom = 8.dp)
                                            .semantics { heading() },
                                        style = CoderTheme.type.label, color = colors.contentSecondary)
                                }
                                itemsIndexed(groupRows, key = { _, row -> row.id }) { index, row ->
                                    workspaceListRow(row, index, groupRows.size, narrow)
                                }
                            }
                        } else {
                            itemsIndexed(rows, key = { _, row -> row.id }) { index, row ->
                                workspaceListRow(row, index, rows.size, narrow)
                            }
                        }
                        if (feed.nextOffset != null && error == null && !feed.loading) item {
                            LaunchedEffect(feed, feed.nextOffset) { feed.more() }
                            Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
                        }
                    }
                    if (creates && !batch.selecting && !empty) CreateButton(R.string.create_title,
                        Modifier.align(Alignment.BottomEnd).padding(16.dp), onClick = onCreate)
                    if (shown == null) SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
                }
                if (batch.selecting) BatchBar(batch, enabled = error == null)
            }
        }
    }, chat = { split ->
        if (files != null) FilesPage(files, controller::closeFiles)
        else if (terminal != null) {
            val workspace = (rows + listOfNotNull(linked)).firstOrNull { row -> row.agents.any { it.id == terminal.agentId } }
            val agent = workspace?.agents?.first { it.id == terminal.agentId }
            LaunchedEffect(lifecycle, terminal) { lifecycle.repeatOnStart { detail.followRegion() } }
            TerminalPage(terminal, agent?.lifecycle, agent?.let { detail.forwardHost(workspace, it) }, controller::closeTerminal)
        } else if (form != null) Box(Modifier.fillMaxSize()) {
            CreateWorkspacePage(form, openLink = { link -> visit { link.toHttpUrl() } }, onCreated = { row ->
                form.close()
                controller.closeTerminal()
                controller.closeFiles()
                linked = row
                selection.page = row.id
                onMade()
            })
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
        } else if (shown == null) WorkspaceStartPage(if (offline) emptyList() else rows, controller.userId, now,
            icon = { icons?.image(it.templateIcon) }, onOpen = { selection.page = it.id },
            onFind = if (batch.selecting) null else ({ searchOpen = true }))
        else key(shown.id) {
            // The list and its selection stay beside the page, and Back ends the selection first.
            val leave = { if (split && ownList && batch.selecting) batch.end() else selection.page = null }
            BackKeys(leave.takeIf { covers })
            Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                WorkspaceActions(controller, detail, detail.current(shown), now, icons?.image(shown.templateIcon), onChat,
                    dashboard = { version -> visit { dashboard(shown, version) } },
                    dismiss = leave,
                    selection, asPage = true, beside = columnBack || split && !covers, onAttach = onAttach, onDebug = onDebug)
                SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
            }
        }
    })
    if (whole) return
    BatchReviews(batch, now)
    if (unavailable) AlertDialog(onDismissRequest = { unavailable = false },
        title = { Text(stringResource(R.string.ws_template_unavailable), style = CoderTheme.type.heading) },
        text = { Text(stringResource(R.string.ws_template_unavailable_detail), style = CoderTheme.type.body) },
        confirmButton = { TextButton(onClick = { unavailable = false }) { Text(stringResource(android.R.string.ok)) } })
    controller.requestedLog?.let { row ->
        BuildLog(controller.builds, row, now) { controller.requestedLog = null }
    }
    if (selection.filtering) {
        LaunchedEffect(lifecycle) { lifecycle.repeatOnStart { controller.loadChoices() } }
        WorkspaceFilterSheet(query, controller.choices, page?.total, loading = page == null && error == null, ::apply,
            reset = if (filtered || controller.search.isNotBlank()) ::reset else null) { selection.filtering = false }
    }
    if (selection.actions != null && page != null) {
        val row = rows.firstOrNull { it.id == selection.actions }
        if (row?.templateLoaded != true || error != null) LaunchedEffect(selection.actions) { selection.actions = null }
        else WorkspaceActions(controller, null, row, now, icons?.image(row.templateIcon), onChat,
            dashboard = { version -> visit { dashboard(row, version) } }, dismiss = { selection.actions = null }, selection, onAttach = onAttach,
            onTerminal = { onTake(row) })
    }
}

internal enum class WorkspaceGroupKind(val heading: Int) {
    Running(R.string.conversation_running),
    Failed(R.string.workspace_status_failed),
    Stopped(R.string.workspace_status_stopped),
}

internal fun workspaceGroup(row: Workspace): WorkspaceGroupKind = when (row.build.status) {
    BuildStatus.Running, BuildStatus.Starting, BuildStatus.Pending -> WorkspaceGroupKind.Running
    BuildStatus.Failed -> WorkspaceGroupKind.Failed
    else -> WorkspaceGroupKind.Stopped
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
