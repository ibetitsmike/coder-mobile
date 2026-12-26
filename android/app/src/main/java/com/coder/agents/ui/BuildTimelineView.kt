package com.coder.agents.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*

private val TimingStage.label get() = when (this) {
    TimingStage.Init -> R.string.timeline_init
    TimingStage.Plan -> R.string.timeline_plan
    TimingStage.Apply -> R.string.timeline_apply
    TimingStage.Graph -> R.string.timeline_graph
    TimingStage.Connect -> R.string.timeline_connect
    TimingStage.Start -> R.string.timeline_start
}

private val TimingStage.help get() = when (this) {
    TimingStage.Init -> R.string.timeline_init_help
    TimingStage.Plan -> R.string.timeline_plan_help
    TimingStage.Apply -> R.string.timeline_apply_help
    TimingStage.Graph -> R.string.timeline_graph_help
    TimingStage.Connect -> R.string.timeline_connect_help
    TimingStage.Start -> R.string.timeline_start_help
}

@Composable
private fun TimelineStage.section() =
    if (agentId == null) stringResource(R.string.timeline_provisioning) else stringResource(R.string.timeline_agent, agentName)

// WorkspaceTimings.tsx:101-140. It shows only for a completed build.
@Composable
internal fun BuildTimelineSection(builds: WorkspaceBuilds, build: WorkspaceBuild, expected: ExpectedTimings, onStage: (TimelineStage) -> Unit) {
    if (build.completed == null) return
    val timings = retain(builds, build.id) { BuildTimings { builds.timings(build.id) } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember(timings) { mutableIntStateOf(0) }
    LaunchedEffect(lifecycle, timings, expected, attempt) { lifecycle.repeatOnStart { timings.load(expected) } }
    if (timings.empty) return
    val timeline = timings.timeline?.takeIf { it.drawable }
    var expanded by rememberSaveable(build.id) { mutableStateOf(false) }
    SettingsGroup {
        when {
            timeline != null -> {
                TimelineHeader(timeline.total, expanded) { expanded = !expanded }
                if (expanded) for ((_, stages) in timeline.stages.groupBy { it.agentId }) {
                    Text(stages.first().section(), Modifier.padding(top = 12.dp, bottom = 4.dp).semantics { heading() },
                        style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
                    for (stage in stages) StageRow(stage, timeline.range) { onStage(stage) }
                }
            }
            timings.failed -> Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.timeline_load_failed), Modifier.weight(1f), style = CoderTheme.type.bodySmall)
                TextButton(onClick = { attempt++ }) { Text(stringResource(R.string.chat_retry)) }
            }
            else -> Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoderSpinner(label = null)
                Text(stringResource(R.string.timeline_loading), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun TimelineHeader(total: TimeRange?, expanded: Boolean, onClick: () -> Unit) {
    val state = stringResource(if (expanded) R.string.receipt_expanded else R.string.receipt_collapsed)
    Row(Modifier.fillMaxWidth().semantics { stateDescription = state }.clickable(role = Role.Button, onClick = onClick)
        .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        DetailIcon(R.drawable.ic_clock)
        Text(stringResource(R.string.timeline_title), Modifier.weight(1f), style = CoderTheme.type.listTitle)
        total?.let { Text(timingText(it.millis), style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary) }
        Chevron(expanded)
    }
}

@Composable
private fun StageRow(stage: TimelineStage, total: TimeRange?, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    val label = stringResource(if (stage.agentId == null) R.string.timeline_show_resources else R.string.timeline_show_scripts)
    Column(Modifier.fillMaxWidth()
        .then(if (stage.opens) Modifier.clickable(onClickLabel = label, role = Role.Button, onClick = onClick)
            else Modifier.semantics(mergeDescendants = true) {})
        .heightIn(min = 48.dp).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (stage.failed) Icon(painterResource(R.drawable.ic_error), stringResource(R.string.timeline_failed),
                Modifier.size(16.dp), tint = colors.contentDestructive)
            Text(stringResource(stage.stage.label), Modifier.weight(1f), style = CoderTheme.type.listTitle)
            if (stage.range != null) {
                val duration = stage.duration
                Text(duration?.let(::timingText) ?: stringResource(R.string.timeline_invalid), style = CoderTheme.type.mono,
                    color = if (duration == null) colors.contentDestructive else colors.contentSecondary)
            }
            if (stage.opens) Chevron(false)
        }
        stage.range?.let { TimelineBar(it, total, if (stage.failed) colors.contentDestructive else colors.contentLink) }
    }
}

// Never thinner than a visible sliver and never past the track's end.
@Composable
private fun TimelineBar(range: TimeRange, total: TimeRange?, color: Color) {
    val track = CoderTheme.colors.surfaceQuaternary
    val place = total?.let(range::within) ?: BarPlace(0.0, 0.0)
    Canvas(Modifier.fillMaxWidth().height(6.dp)) {
        val radius = CornerRadius(size.height / 2)
        drawRoundRect(track, cornerRadius = radius)
        val width = (size.width * place.width.toFloat()).coerceIn(4.dp.toPx().coerceAtMost(size.width), size.width)
        val left = (size.width * place.offset.toFloat()).coerceAtMost(size.width - width)
        drawRoundRect(color, Offset(left, 0f), Size(width, size.height), radius)
    }
}

@Composable
internal fun TimelineStageSheet(stage: TimelineStage, onBack: () -> Unit) {
    val title = stringResource(stage.stage.label)
    AgentSheet(onDismissRequest = onBack, modifier = Modifier.semantics { paneTitle = title }) { TimelineStagePage(stage, onBack) }
}

// ResourcesChart.tsx and ScriptsChart.tsx: each row's bar is on the stage's scale.
@Composable
internal fun ColumnScope.TimelineStagePage(stage: TimelineStage, onBack: () -> Unit) {
    var filter by rememberSaveable { mutableStateOf("") }
    SheetHeader(stringResource(stage.stage.label), stage.section(), onBack)
    SearchField(filter, { filter = it }, stringResource(R.string.timeline_filter),
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp))
    val resources = stage.resources.filter { it.name.contains(filter.trim(), ignoreCase = true) }
    val scripts = stage.scripts.filter { it.name.contains(filter.trim(), ignoreCase = true) }
    LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp)) {
        items(resources) { ResourceRow(it, stage.range) }
        items(scripts) { ScriptRow(it, stage.range) }
        if (resources.isEmpty() && scripts.isEmpty()) item {
            Text(stringResource(R.string.ws_history_empty), Modifier.padding(vertical = 12.dp), style = CoderTheme.type.bodySmall)
        }
        item {
            Text(stringResource(stage.stage.help), Modifier.padding(vertical = 12.dp), style = CoderTheme.type.caption,
                color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun ResourceRow(resource: ResourceTiming, total: TimeRange?) {
    val colors = CoderTheme.colors
    // legendsByAction (ResourcesChart.tsx:147-170).
    val tone = when (resource.action) {
        "create" -> colors.contentSuccess
        "delete" -> colors.contentWarning
        "read" -> colors.badgeSkyContent
        else -> null
    }
    TimingRow(if (resource.boundary) stringResource(R.string.timeline_total_stage) else resource.name, resource.range, total,
        tone ?: colors.contentLink) {
        Text(listOf(resource.action, resource.source).filter { it.isNotEmpty() }.joinToString(" · "),
            style = CoderTheme.type.caption, color = tone ?: colors.contentSecondary)
    }
}

@Composable
private fun ScriptRow(script: ScriptTiming, total: TimeRange?) {
    val colors = CoderTheme.colors
    // legendsByStatus and tooltipContent (ScriptsChart.tsx:119-168): the agent
    // reports 255 without an exit code, so only the statuses with one show it.
    val (label, tone, detail) = when (script.status) {
        "ok" -> Triple(R.string.timeline_script_ok, colors.contentSuccess, null)
        "exit_failure" -> Triple(R.string.timeline_script_failure, colors.contentDestructive, null)
        "timed_out" -> Triple(R.string.timeline_script_timed_out, colors.contentWarning, R.string.timeline_script_timed_out_detail)
        "pipes_left_open" -> Triple(R.string.timeline_script_pipes, colors.contentWarning, R.string.timeline_script_pipes_detail)
        "skipped" -> Triple(R.string.timeline_script_skipped, colors.contentSecondary, R.string.timeline_script_skipped_detail)
        "canceled" -> Triple(R.string.timeline_script_canceled, colors.contentLink, R.string.timeline_script_canceled_detail)
        else -> Triple(null, colors.contentSecondary, null)
    }
    TimingRow(script.name, script.range, total, tone) {
        Text(label?.let { stringResource(it) } ?: script.status, style = CoderTheme.type.caption, color = tone)
        Text(detail?.let { stringResource(it) } ?: stringResource(R.string.timeline_script_exit_code, script.exitCode),
            style = CoderTheme.type.caption, color = colors.contentSecondary)
    }
}

@Composable
private fun TimingRow(name: String, range: TimeRange, total: TimeRange?, color: Color, details: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(name, Modifier.weight(1f), style = CoderTheme.type.mono, maxLines = 3, overflow = TextOverflow.Ellipsis)
            Text(timingText(range.millis), style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary)
        }
        details()
        Spacer(Modifier.height(4.dp))
        TimelineBar(range, total, color)
    }
}
