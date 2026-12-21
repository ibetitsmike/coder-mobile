package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.SessionExpired
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildHistory
import com.coder.agents.workspaces.HistoricalBuild
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuilds
import java.time.Instant
import kotlinx.coroutines.launch

@Composable
internal fun BuildHistorySheet(builds: WorkspaceBuilds, row: Workspace, now: Instant, onExpired: () -> Unit, back: () -> Unit) {
    val id = row.id
    val history = retain(builds, id, row.build.id, row.build.status) { BuildHistory { builds.history(id, it) } }
    val scope = rememberCoroutineScope()
    suspend fun next() {
        try {
            history.load()
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    LaunchedEffect(history) {
        if (history.entries.isEmpty() && history.failure == null) next()
    }
    val title = stringResource(R.string.ws_history)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    AgentSheet(onDismissRequest = back, modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = back) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
                Column {
                    Text(title, style = type.heading)
                    Text(row.name, style = type.mono, color = colors.contentSecondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            HorizontalDivider(color = colors.borderDefault)
            LazyColumn(contentPadding = PaddingValues(vertical = 12.dp)) {
                items(history.entries, key = { it.build.id }) { entry ->
                    BuildHistoryRow(entry, now)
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
private fun BuildHistoryRow(entry: HistoricalBuild, now: Instant) {
    val context = LocalContext.current
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    val build = entry.build
    val attribution = buildAttribution(entry.reason.orEmpty(), build.transition)
    val author = when (attribution?.byCoder) {
        true -> stringResource(R.string.wordmark)
        false -> entry.initiatorName
        null -> null
    }
    val transition = build.transition.replaceFirstChar { it.uppercase() }
    val label = if (author.isNullOrBlank()) transition else stringResource(R.string.ws_history_by, transition, author)
    Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).clickable(role = Role.Button) {
        context.openWebLink(entry.url)
    }.padding(horizontal = 20.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, style = type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            attribution?.reasonLabel?.let { Text(stringResource(it), style = type.listSupporting, color = colors.contentSecondary) }
            build.created?.let { Text(relativeTime(it, now), style = type.caption, color = colors.contentSecondary) }
        }
        build.jobStatus?.let { BuildJobBadge(it) }
        Icon(painterResource(R.drawable.ic_external), null, Modifier.size(16.dp), tint = colors.contentSecondary)
    }
}
