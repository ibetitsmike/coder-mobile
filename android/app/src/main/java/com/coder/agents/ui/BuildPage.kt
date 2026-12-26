package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.optionalRequest
import com.coder.agents.conversation.Overflow
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import java.time.Duration
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

// "Build #N" (WorkspaceBuildPageView.tsx:117-237).
@Composable
internal fun ColumnScope.BuildPage(builds: WorkspaceBuilds, row: Workspace, entry: HistoricalBuild,
    onStage: (TimelineStage) -> Unit, onBack: () -> Unit) {
    val build = entry.build
    val context = LocalContext.current
    SheetHeader(stringResource(R.string.build_title, build.number), row.name, onBack) {
        ShareLogButton(build.logFile(row.name)) { builds.logs(build).logText() }
        IconButton(onClick = { context.openWebLink(entry.url) }) {
            Icon(painterResource(R.drawable.ic_external), stringResource(R.string.ws_open_dashboard), Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
    }
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
        .padding(horizontal = 16.dp).padding(top = 16.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        BuildFacts(entry)
        build.error?.let { Text(it, Modifier.padding(horizontal = 4.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentDestructive) }
        // WorkspaceBuildPageView.tsx:210-226.
        if (build.transition == "delete" && build.jobStatus == BuildStatus.Failed) OrphanNotice("coder rm ${row.ownerName}/${row.name} --orphan")
        // The row follows the latest build live.
        val latest = build.id == row.build.id
        BuildTimelineSection(builds, build, (if (latest) row.agents else entry.agents).expectedTimings(latest), onStage)
        val logs = LocalWorkspaceLogs.current
        var retries by remember(build.id) { mutableIntStateOf(0) }
        if (logs != null) DetailSection(stringResource(R.string.ws_build_log), outlined = true) {
            key(build.id, retries) {
                BuildSection(logs, build.id, if (build.logsOverflowed) Overflow.Truncated else Overflow.None,
                    build.active, viewportLines = 16, retry = { retries++ })
            }
        }
        BuildParameters(builds, row, build)
    }
}

@Composable
private fun BuildFacts(entry: HistoricalBuild) {
    val build = entry.build
    val attribution = buildAttribution(entry.reason.orEmpty(), build.transition)
    val started = build.started
    val completed = build.completed
    val duration = if (started == null || completed == null) stringResource(R.string.build_in_progress)
        else Duration.between(started, completed).seconds.let { pluralStringResource(R.plurals.ws_tool_seconds, it.toInt(), it) }
    val facts = listOfNotNull(
        build.versionName?.let { R.string.build_version to it },
        R.string.build_duration to duration,
        build.created?.let { R.string.build_started to DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            .format(it.atZone(ZoneId.systemDefault())) },
        R.string.build_action to build.action,
        attribution?.reasonLabel?.let { R.string.build_reason to stringResource(it) },
    )
    SettingsGroup {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            DetailIcon(R.drawable.ic_person)
            Text(buildAuthor(entry, attribution) ?: entry.initiatorName.orEmpty(), Modifier.weight(1f), style = CoderTheme.type.listTitle)
            build.jobStatus?.let { BuildJobBadge(it) }
        }
        for ((label, value) in facts) {
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            Fact(label, value)
        }
    }
}

@Composable
private fun BuildParameters(builds: WorkspaceBuilds, row: Workspace, build: WorkspaceBuild) {
    var values by remember(build.id) { mutableStateOf<List<BuildValue>?>(null) }
    var failed by remember(build.id) { mutableStateOf(false) }
    var attempt by remember(build.id) { mutableIntStateOf(0) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, build.id, attempt) {
        lifecycle.repeatOnStart {
            if (values != null) return@repeatOnStart
            failed = false
            values = optionalRequest { builds.values(row, build) }
            failed = values == null
        }
    }
    val shown = values.orEmpty()
    if (!failed && shown.isEmpty()) return
    val hidden = stringResource(R.string.build_value_hidden)
    DetailSection(stringResource(R.string.build_parameters)) {
        if (failed) Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.build_parameters_failed), Modifier.weight(1f), style = CoderTheme.type.bodySmall)
            TextButton(onClick = { attempt++ }) { Text(stringResource(R.string.chat_retry)) }
        }
        shown.forEachIndexed { index, value ->
            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
            Fact(value.title, value.value ?: hidden)
        }
    }
}

@Composable
private fun OrphanNotice(command: String) = NoteCard(CoderTheme.colors.contentDestructive) {
    Text(stringResource(R.string.build_orphan), style = CoderTheme.type.bodySmall)
    Row(verticalAlignment = Alignment.CenterVertically) {
        SelectionContainer(Modifier.weight(1f)) { Text(command, style = CoderTheme.type.mono) }
        CopyButton(command, stringResource(R.string.build_orphan_copy))
    }
}
