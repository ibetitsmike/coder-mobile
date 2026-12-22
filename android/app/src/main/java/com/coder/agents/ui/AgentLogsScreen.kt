package com.coder.agents.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import java.io.File
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// determineScriptDisplayColor (AgentLogs.tsx:385-396), so a source keeps the
// web's dot color.
private val scriptDotColors = listOf(
    0x85A3B2, 0xA37EB2, 0xC29FDE, 0x90B3D7, 0x829AC7, 0x728B8E, 0x506080, 0x5654B0, 0x6B56D6, 0x7847CC,
).map { Color((0xFF000000L or it.toLong()).toInt()) }

@Composable
internal fun AgentLogsScreen(agent: WorkspaceAgent, logs: AgentLogsModel, onBack: () -> Unit) {
    val title = stringResource(R.string.agent_logs_title)
    BackHandler(onBack = onBack)
    var search by rememberSaveable(logs.agentId) { mutableStateOf("") }
    var chosen by rememberSaveable(logs.agentId) { mutableStateOf<String?>(null) }
    val view = agentLogsView(agent, logs.entries, search, chosen)
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val copied = stringResource(R.string.agent_logs_copied)
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onBack) {
                    Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
                }
                Column(Modifier.weight(1f)) {
                    Text(title, style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(agent.name, style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                LogsActions(view) { scope.launch { snackbar.showSnackbar(copied) } }
            }
            SearchField(search, { search = it }, stringResource(R.string.agent_logs_search),
                Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 8.dp))
            AgentLogsBody(agent, logs, view, Modifier.weight(1f), onSelect = { chosen = it })
        }
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
    }
}

@Composable
internal fun AgentLogsSheet(agent: WorkspaceAgent, logs: AgentLogsModel, onBack: () -> Unit) {
    val title = stringResource(R.string.agent_logs_title)
    var search by rememberSaveable(logs.agentId) { mutableStateOf("") }
    var chosen by rememberSaveable(logs.agentId) { mutableStateOf<String?>(null) }
    val view = agentLogsView(agent, logs.entries, search, chosen)
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val copied = stringResource(R.string.agent_logs_copied)
    AgentSheet(onDismissRequest = onBack, modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onBack) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
                Column(Modifier.weight(1f)) {
                    Text(title, style = CoderTheme.type.heading)
                    Text(agent.name, style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                LogsActions(view) { scope.launch { snackbar.showSnackbar(copied) } }
            }
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            SearchField(search, { search = it }, stringResource(R.string.agent_logs_search),
                Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 8.dp))
            AgentLogsBody(agent, logs, view, Modifier.weight(1f, fill = false), onSelect = { chosen = it })
            SnackbarHost(snackbar, Modifier.align(Alignment.CenterHorizontally))
        }
    }
}

// The shown lines with their tabs, shared by the screen and the sheet so Copy
// and Share hand over exactly what is on display.
internal class AgentLogsView(
    val agent: WorkspaceAgent,
    val tabs: List<AgentLogTab>,
    val selected: AgentLogTab,
    val lines: List<AgentLogEntry>,
)

@Composable
internal fun agentLogsView(agent: WorkspaceAgent, entries: List<AgentLogEntry>, search: String,
    chosen: String?): AgentLogsView {
    val all = stringResource(R.string.agent_logs_all)
    return remember(agent, entries, search, chosen, all) {
        val tabs = agentLogTabs(agent, entries, all)
        val selected = selectedAgentLogTab(tabs, chosen)
        AgentLogsView(agent, tabs, selected, agentLogMatches(entries, selected, search))
    }
}

// A file, because a long log does not fit in an intent. Only the last one stays.
private suspend fun Context.shareText(name: String, text: String, title: String) {
    val uri = withContext(Dispatchers.IO) {
        val directory = File(cacheDir, "logs").apply { deleteRecursively(); mkdirs() }
        val file = File(directory, name.replace('/', '-')).apply { writeText(text) }
        FileProvider.getUriForFile(this@shareText, "$packageName.camera", file)
    }
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    send.clipData = ClipData.newRawUri(name, uri)
    startActivity(Intent.createChooser(send, title))
}

@Composable
private fun LogsActions(view: AgentLogsView, onCopied: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val copy = stringResource(R.string.agent_logs_copy)
    val share = stringResource(R.string.agent_logs_share)
    IconButton(enabled = view.lines.isNotEmpty(), onClick = {
        try {
            context.copySensitive(copy, agentLogsText(view.lines))
            onCopied()
        } catch (_: RuntimeException) {
            Toast.makeText(context, R.string.action_copy_failed, Toast.LENGTH_SHORT).show()
        }
    }) {
        Icon(painterResource(R.drawable.ic_copy_message), copy, Modifier.size(20.dp),
            tint = CoderTheme.colors.contentSecondary)
    }
    IconButton(enabled = view.lines.isNotEmpty(), onClick = {
        scope.launch {
            try {
                context.shareText(agentLogsFileName(view.agent.name, view.selected), agentLogsText(view.lines), share)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                Toast.makeText(context, R.string.agent_logs_share_failed, Toast.LENGTH_SHORT).show()
            }
        }
    }) {
        Icon(painterResource(R.drawable.ic_action_share), share, Modifier.size(20.dp),
            tint = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun AgentLogsBody(agent: WorkspaceAgent, logs: AgentLogsModel, view: AgentLogsView,
    modifier: Modifier, onSelect: (String) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember(logs.agentId) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, logs, attempt) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { logs.watch() }
    }
    Column(modifier) {
        if (view.tabs.size > 1) {
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                view.tabs.forEach { tab ->
                    LogTabChip(tab, tab.id == view.selected.id) { onSelect(tab.id) }
                }
            }
        }
        if (agent.logsOverflowed) {
            LogsNotice(R.drawable.ic_error, CoderTheme.colors.contentWarning,
                stringResource(R.string.agent_logs_overflowed),
                stringResource(R.string.agent_logs_overflowed_detail))
        }
        if (logs.failed) {
            LogsNotice(R.drawable.ic_error, CoderTheme.colors.contentDestructive,
                stringResource(R.string.agent_logs_watch_failed, agent.name), null)
            TextButton(onClick = { attempt++ }) { Text(stringResource(R.string.chat_retry)) }
        }
        when {
            logs.loading && logs.entries.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f, fill = false),
                contentAlignment = Alignment.Center) { CoderSpinner() }
            logs.entries.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f, fill = false),
                contentAlignment = Alignment.Center) {
                Text(if (agent.lifecycle == "starting" || agent.lifecycle == "created")
                    stringResource(R.string.agent_logs_empty_starting)
                    else stringResource(R.string.agent_logs_empty),
                    style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
            }
            view.lines.isEmpty() -> Text(stringResource(R.string.agent_logs_no_matches),
                Modifier.fillMaxWidth().padding(20.dp), style = CoderTheme.type.body,
                color = CoderTheme.colors.contentSecondary)
            else -> AgentLogLines(view, Modifier.weight(1f, fill = false))
        }
    }
}

// The lines, following the newest until the reader scrolls up, the way
// ToolLog does (AgentLogsScreen.swift).
@Composable
private fun AgentLogLines(view: AgentLogsView, modifier: Modifier) {
    val list = rememberLazyListState()
    var following by remember { mutableStateOf(true) }
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress to list.layoutInfo }.collect { (scrolling, layout) ->
            if (layout.totalItemsCount == 0) return@collect
            val atBottom = !list.canScrollForward
            if (scrolling || atBottom) following = atBottom
            else if (following) list.requestScrollToItem(layout.totalItemsCount - 1)
        }
    }
    // Beside a large timestamp a narrow screen has no room for the output.
    val stacked = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() / fontScale } < 300.dp
    Box(modifier) {
        val markers = remember(view) {
            agentLogMarkers(view.lines, view.selected.id == AgentLogTab.All.id, view.agent.logSources)
        }
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(vertical = 12.dp)) {
            itemsIndexed(view.lines, key = { _, entry -> entry.id }) { index, entry ->
                AgentLogLineRow(entry, markers[index], showsSource = view.selected.id == AgentLogTab.All.id,
                    stacked = stacked)
            }
        }
        if (!following) {
            IconButton(onClick = {
                following = true
                list.requestScrollToItem(view.lines.lastIndex)
            }, modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp)
                .background(CoderTheme.colors.surfaceRaised, CircleShape)
                .border(1.dp, CoderTheme.colors.borderDefault, CircleShape)) {
                Icon(painterResource(R.drawable.ic_down), stringResource(R.string.agent_logs_follow),
                    tint = CoderTheme.colors.contentPrimary)
            }
        }
    }
}

// One line: its source in All logs, the time, and the output in its level's
// color with ANSI styles (AgentLogLine.tsx, LogLine.tsx:22-30).
@Composable
private fun AgentLogLineRow(entry: AgentLogEntry, marker: String?, showsSource: Boolean, stacked: Boolean) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.diff.copy(lineHeight = 20.sp)
    val rowHeight = with(LocalDensity.current) { style.lineHeight.toDp() }
    val clock = remember { DateTimeFormatter.ofPattern("HH:mm:ss.SSS", Locale.ROOT).withZone(ZoneId.systemDefault()) }
    val (surface, tint) = when (entry.level) {
        "warn" -> colors.badgeOrangeSurface to colors.contentWarning
        "error" -> colors.badgeRedSurface to colors.contentDestructive
        "debug" -> colors.badgeSkySurface to colors.badgeSkyContent
        else -> colors.surfacePrimary to colors.contentPrimary
    }
    val time: @Composable () -> Unit = {
        entry.created?.let { Text(clock.format(it), style = style, color = colors.contentSecondary, softWrap = false) }
    }
    val output: @Composable () -> Unit = {
        SelectionContainer { Text(startupOutput(entry.output), style = style, color = tint) }
    }
    Row(Modifier.fillMaxWidth().background(surface).padding(horizontal = 16.dp, vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (showsSource) Box(Modifier.size(14.dp, rowHeight), contentAlignment = Alignment.Center) {
            marker?.let { SourceIcon(it) }
        }
        if (stacked) Column { time(); output() } else {
            time()
            output()
        }
    }
}

// The play glyph of the startup script, else the source's colored dot
// (AgentLogs.tsx:383-399).
@Composable
private fun SourceIcon(displayName: String) {
    if (displayName == startupScriptName) {
        Icon(painterResource(R.drawable.ic_start), null, Modifier.size(14.dp),
            tint = CoderTheme.colors.contentSecondary)
    } else {
        Box(Modifier.size(10.dp).background(scriptDotColors[agentLogColorIndex(displayName)], CircleShape))
    }
}

// All logs then one capsule per source, sideways like the workspace chips
// (AgentLogTabsBar.swift).
@Composable
private fun LogTabChip(tab: AgentLogTab, selected: Boolean, onSelect: (String) -> Unit) {
    val colors = CoderTheme.colors
    val failed = stringResource(R.string.agent_logs_failed_tab)
    Row(Modifier.heightIn(min = 48.dp)
        .background(if (selected) colors.surfaceTertiary else colors.surfaceSecondary, RoundedCornerShape(6.dp))
        .border(1.dp, if (selected) colors.borderSecondary else colors.borderDefault, RoundedCornerShape(6.dp))
        .selectable(selected, role = Role.Tab, onClick = { onSelect(tab.id) })
        .padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        when {
            tab.id == AgentLogTab.All.id -> Icon(painterResource(R.drawable.ic_receipt_file_text), null,
                Modifier.size(16.dp), tint = colors.contentSecondary)
            tab.failed -> Icon(painterResource(R.drawable.ic_error), failed, Modifier.size(16.dp),
                tint = colors.contentWarning)
            tab.startup -> Icon(painterResource(R.drawable.ic_start), null, Modifier.size(14.dp),
                tint = colors.contentSecondary)
            else -> Box(Modifier.size(10.dp).background(scriptDotColors[agentLogColorIndex(tab.title)], CircleShape))
        }
        Text(tab.title, style = CoderTheme.type.bodySmall, fontWeight = FontWeight.Medium,
            color = if (selected) colors.contentPrimary else colors.contentSecondary, maxLines = 1)
    }
}

// The overflow notice and the stream's failure, above the lines
// (AgentLogsNotice.swift).
@Composable
private fun LogsNotice(icon: Int, tint: Color, title: String, detail: String?) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = tint)
        Column {
            Text(title, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            detail?.let { Text(it, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary) }
        }
    }
}

// The badge on an agent's Startup logs row (AgentRow.tsx:165-166): scripts
// still running while the agent starts, or a warning when starting failed or
// a script failed.
@Composable
internal fun StartupLogsBadge(agent: WorkspaceAgent) {
    val colors = CoderTheme.colors
    when (agentLogsBadge(agent)) {
        AgentLogsBadge.Warning -> Icon(painterResource(R.drawable.ic_error),
            stringResource(R.string.agent_logs_problem), Modifier.size(16.dp), tint = colors.contentWarning)
        AgentLogsBadge.Running -> {
            val count = runningStartupScripts(agent)
            val label = pluralStringResource(R.plurals.agent_logs_running, count, count)
            Row(Modifier.semantics(mergeDescendants = true) { contentDescription = label },
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                CoderSpinner(12.dp, colors.contentSecondary, label = null)
                Text(count.toString(), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            }
        }
        AgentLogsBadge.None -> {}
    }
}
