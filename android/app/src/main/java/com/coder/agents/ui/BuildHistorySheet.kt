package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildHistory
import com.coder.agents.workspaces.HistoricalBuild
import com.coder.agents.workspaces.TimelineStage
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuilds
import java.time.Instant
import kotlinx.coroutines.launch

@Composable
internal fun BuildHistorySheet(builds: WorkspaceBuilds, row: Workspace, now: Instant, back: () -> Unit) {
    val id = row.id
    val history = retain(builds, id, row.build.id, row.build.status) { BuildHistory { builds.history(id, it) } }
    val scope = rememberCoroutineScope()
    suspend fun next() {
        history.load()
    }
    LaunchedEffect(history) {
        if (history.entries.isEmpty() && history.failure == null) next()
    }
    var opened by retain(id) { mutableStateOf<HistoricalBuild?>(null) }
    var stage by retain(id) { mutableStateOf<TimelineStage?>(null) }
    val list = rememberLazyListState()
    // The latest build follows the workspace; an older one follows the reloaded history.
    val shown = opened?.let { old -> history.entries.firstOrNull { it.build.id == old.build.id } ?: old }
        ?.let { if (it.build.id == row.build.id) it.copy(build = row.build, agents = row.agents) else it }
    val shownStage = stage
    val title = stringResource(R.string.ws_history)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    AgentSheet(onDismissRequest = back, modifier = Modifier.semantics { paneTitle = title }) {
        BackHandler(enabled = shown != null) { if (stage != null) stage = null else opened = null }
        if (shown != null && shownStage != null) TimelineStagePage(shownStage) { stage = null }
        else if (shown != null) BuildPage(builds, row, shown, onStage = { stage = it }) { opened = null }
        else Column(Modifier.fillMaxWidth()) {
            SheetHeader(title, row.name, back)
            HorizontalDivider(color = colors.borderDefault)
            LazyColumn(state = list, contentPadding = PaddingValues(vertical = 12.dp)) {
                items(history.entries, key = { it.build.id }) { entry ->
                    BuildHistoryRow(entry, now) { opened = entry }
                    HorizontalDivider(color = colors.borderDefault)
                }
                item {
                    val error = history.failure
                    when {
                        history.loading -> Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                            CoderSpinner()
                        }
                        error != null -> WorkspaceError(error) { scope.launch { next() } }
                        history.hasMore -> OutlinedButton(onClick = { scope.launch { next() } },
                            modifier = Modifier.padding(16.dp).fillMaxWidth()) {
                            Text(stringResource(R.string.ws_history_more))
                        }
                        history.entries.isEmpty() -> Text(stringResource(R.string.ws_history_empty),
                            Modifier.padding(16.dp), style = type.bodySmall)
                    }
                }
            }
        }
    }
}

@Composable
internal fun SheetHeader(title: String, subtitle: String, onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) {
    Row(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
        Column(Modifier.weight(1f)) {
            Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.heading)
            Text(subtitle, style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }
}

@Composable
private fun BuildHistoryRow(entry: HistoricalBuild, now: Instant, onClick: () -> Unit) {
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    val build = entry.build
    val attribution = buildAttribution(entry.reason.orEmpty(), build.transition)
    val author = buildAuthor(entry, attribution)
    val label = if (author.isNullOrBlank()) build.action else stringResource(R.string.ws_history_by, build.action, author)
    Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).clickable(role = Role.Button, onClick = onClick)
        .padding(horizontal = 20.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, style = type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            attribution?.reasonLabel?.let { Text(stringResource(it), style = type.listSupporting, color = colors.contentSecondary) }
            build.created?.let { Text(relativeTime(it, now), style = type.caption, color = colors.contentSecondary) }
        }
        build.jobStatus?.let { BuildJobBadge(it) }
        Chevron(false)
    }
}
