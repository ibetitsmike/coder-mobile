package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.annotation.PluralsRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.optionalRequest
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import java.time.Instant

private class BatchText(val label: Int, val icon: Int, val progress: Int, val summary: Int, @param:PluralsRes val finished: Int)

private val BatchAction.text get() = when (this) {
    BatchAction.Start -> BatchText(R.string.ws_start, R.drawable.ic_start, R.string.batch_progress_start,
        R.string.batch_summary_start, R.plurals.batch_finished_start)
    BatchAction.Stop -> BatchText(R.string.composer_stop, R.drawable.ic_stop, R.string.batch_progress_stop,
        R.string.batch_summary_stop, R.plurals.batch_finished_stop)
    BatchAction.Update -> BatchText(R.string.ws_update, R.drawable.ic_git_refresh, R.string.batch_progress_update,
        R.string.batch_summary_update, R.plurals.batch_finished_update)
    BatchAction.Favorite -> BatchText(R.string.ws_favorite, R.drawable.ic_star, R.string.batch_progress_favorite,
        R.string.batch_summary_favorite, R.plurals.batch_finished_favorite)
    BatchAction.Unfavorite -> BatchText(R.string.batch_unfavorite, R.drawable.ic_star_off, R.string.batch_progress_unfavorite,
        R.string.batch_summary_unfavorite, R.plurals.batch_finished_unfavorite)
    BatchAction.Delete -> BatchText(R.string.ws_delete, R.drawable.ic_trash, R.string.batch_progress_delete,
        R.string.batch_summary_delete, R.plurals.batch_finished_delete)
}

internal val BatchAction.finishedText get() = text.finished

// "Start", or "Start (3)" when only some of the selection qualifies.
@Composable
private fun WorkspaceBatch.label(action: BatchAction): String {
    val name = stringResource(action.text.label)
    val count = eligible(action).size
    return if (count in 1..<rows.size) stringResource(R.string.batch_counted, name, count) else name
}

@Composable
internal fun BatchHeader(batch: WorkspaceBatch) {
    val count = batch.rows.size
    BackHandler { batch.end() }
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 8.dp).padding(top = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = batch::end, enabled = !batch.running) {
            Icon(painterResource(R.drawable.ic_cross), stringResource(R.string.batch_done), Modifier.size(20.dp))
        }
        Text(if (count == 0) stringResource(R.string.batch_select_workspaces) else stringResource(R.string.batch_selected, count),
            Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite; heading() }, style = CoderTheme.type.listTitle)
        TextButton(onClick = batch::toggleAll, enabled = !batch.running) {
            Text(stringResource(if (batch.allSelected) R.string.batch_deselect_all else R.string.batch_select_all), style = CoderTheme.type.button)
        }
    }
}

@Composable
internal fun BatchBar(batch: WorkspaceBatch, enabled: Boolean) {
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    batch.progress?.let { return BatchProgressBar(it, batch.canceling, batch::cancelRest) }
    var more by remember { mutableStateOf(false) }
    val extra = listOf(BatchAction.Favorite, BatchAction.Unfavorite, BatchAction.Delete)
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
        for (action in listOf(BatchAction.Start, BatchAction.Stop, BatchAction.Update)) {
            // Update opens a review that also tells why nothing can be updated.
            val on = enabled && if (action == BatchAction.Update) batch.rows.isNotEmpty() else batch.eligible(action).isNotEmpty()
            BarItem(action.text.icon, batch.label(action), on, Modifier.weight(1f)) { batch.choose(action) }
        }
        Box(Modifier.weight(1f)) {
            BarItem(R.drawable.ic_more, stringResource(R.string.batch_more), enabled && extra.any { batch.eligible(it).isNotEmpty() },
                Modifier.fillMaxWidth()) { more = true }
            DropdownMenu(more, { more = false }) {
                for (action in extra) {
                    val on = batch.eligible(action).isNotEmpty()
                    val color = if (action == BatchAction.Delete && on) CoderTheme.colors.contentDestructive else LocalContentColor.current
                    DropdownMenuItem({ Text(batch.label(action), style = CoderTheme.type.body) }, { more = false; batch.choose(action) },
                        enabled = on, colors = MenuDefaults.itemColors(textColor = color, leadingIconColor = color),
                        leadingIcon = { Icon(painterResource(action.text.icon), null, Modifier.size(20.dp)) })
                }
            }
        }
    }
}

@Composable
private fun BarItem(icon: Int, label: String, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Column(modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick).heightIn(min = 72.dp)
        .padding(horizontal = 2.dp, vertical = 8.dp).alpha(if (enabled) 1f else 0.38f), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
        Icon(painterResource(icon), null, Modifier.size(24.dp))
        Text(label, style = CoderTheme.type.label, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun BatchProgressBar(progress: BatchProgress, canceling: Boolean, onCancel: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 72.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            LinearProgressIndicator({ progress.completed.toFloat() / progress.total }, Modifier.fillMaxWidth(),
                color = CoderTheme.colors.contentPrimary, trackColor = CoderTheme.colors.surfaceQuaternary)
            Text(stringResource(progress.action.text.progress, minOf(progress.completed + 1, progress.total), progress.total),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.caption,
                color = CoderTheme.colors.contentSecondary)
        }
        TextButton(onClick = onCancel, enabled = !canceling) { Text(stringResource(R.string.batch_cancel_remaining), style = CoderTheme.type.button) }
    }
}

// The banner of a run that did not do everything.
@Composable
internal fun BatchSummaryCard(batch: WorkspaceBatch) {
    val summary = batch.summary ?: return Spacer(Modifier.height(8.dp))
    val text = listOfNotNull(
        stringResource(summary.action.text.summary, summary.done, summary.total),
        if (summary.failed == 0) null else stringResource(R.string.batch_summary_failed, summary.failed),
        if (summary.notStarted == 0) null else stringResource(R.string.batch_summary_not_started, summary.notStarted),
    ).joinToString(" ")
    Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        NoteCard(CoderTheme.colors.contentDestructive) {
            Text(text, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.bodySmall)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = batch::retry, enabled = batch.retryable.isNotEmpty()) { Text(stringResource(R.string.chat_retry)) }
                TextButton(onClick = batch::dismissSummary) { Text(stringResource(R.string.batch_dismiss)) }
            }
        }
    }
}

@Composable
internal fun BatchRow(batch: WorkspaceBatch, row: Workspace, data: WorkspaceRowData, now: Instant, enabled: Boolean, narrow: Boolean, modifier: Modifier) {
    val checked = row in batch
    val on = enabled && row.selectable && !batch.running
    Column(modifier.toggleable(checked, enabled = on, role = Role.Checkbox) { batch.toggle(row) }) {
        Row(Modifier.padding(start = 16.dp).alpha(if (row.selectable) 1f else 0.6f), verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked, onCheckedChange = null, enabled = on)
            WorkspaceRow(data, now, Modifier.weight(1f), narrow = narrow)
        }
        batch.outcomes[row.id]?.let { BatchOutcomeLine(it) }
    }
}

@Composable
private fun BatchOutcomeLine(outcome: BatchOutcome) {
    val colors = CoderTheme.colors
    val (icon, color, text) = when (outcome) {
        BatchOutcome.Done -> Triple(R.drawable.ic_check, colors.contentSuccess, stringResource(R.string.batch_outcome_done))
        BatchOutcome.NotStarted -> Triple(R.drawable.ic_pause, colors.contentSecondary, stringResource(R.string.batch_outcome_not_started))
        is BatchOutcome.Failed -> Triple(R.drawable.ic_error, colors.contentDestructive, when (val error = outcome.error) {
            is HttpFailure -> error.apiMessage
            is ParametersRequired -> stringResource(R.string.batch_outcome_parameters)
            is IllegalStateException, is IllegalArgumentException -> stringResource(R.string.batch_outcome_unavailable)
            else -> null
        } ?: stringResource(R.string.chat_load_failed))
    }
    Row(Modifier.padding(start = 56.dp, end = 16.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(painterResource(icon), null, Modifier.size(16.dp), tint = color)
        Text(text, style = CoderTheme.type.caption, color = color)
    }
}

@Composable
internal fun BatchReviews(batch: WorkspaceBatch, now: Instant) {
    when (val review = batch.review) {
        BatchReview.Stop -> StopDialog(batch)
        BatchReview.Update -> UpdateSheet(batch)
        is BatchReview.Delete -> DeleteSheet(batch, review, now)
        null -> Unit
    }
}

@Composable
private fun StopDialog(batch: WorkspaceBatch) {
    val count = batch.eligible(BatchAction.Stop).size
    if (count == 0) LaunchedEffect(Unit) { batch.dismissReview() }
    AlertDialog(
        onDismissRequest = batch::dismissReview,
        title = { Text(pluralStringResource(R.plurals.batch_stop_title, count, count), style = CoderTheme.type.heading) },
        text = { Text(pluralStringResource(R.plurals.batch_stop_message, count, count), style = CoderTheme.type.body) },
        confirmButton = { TextButton(onClick = { batch.confirm(BatchReview.Stop) }) { Text(stringResource(R.string.composer_stop)) } },
        dismissButton = { TextButton(onClick = batch::dismissReview) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
private fun ReviewSheet(title: String, onDismiss: () -> Unit, button: @Composable () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Row(Modifier.padding(start = 20.dp, end = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f).semantics { heading() }, style = CoderTheme.type.heading)
            TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) }
        }
        Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
        Box(Modifier.padding(16.dp)) { button() }
    }
}

@Composable
private fun SheetButton(text: String, enabled: Boolean, destructive: Boolean = false, onClick: () -> Unit) {
    val colors = if (destructive) ButtonDefaults.buttonColors(containerColor = CoderTheme.colors.contentDestructive,
        contentColor = CoderTheme.colors.surfacePrimary) else ButtonDefaults.buttonColors()
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled, colors = colors) {
        Text(text, style = CoderTheme.type.button, textAlign = TextAlign.Center)
    }
}

// BatchUpdateModalForm.tsx.
@Composable
private fun UpdateSheet(batch: WorkspaceBatch) {
    val groups = UpdateGroups(batch.rows)
    var acknowledged by rememberSaveable { mutableStateOf(false) }
    val versions = remember { mutableStateMapOf<String, String>() }
    val wanted = groups.ready.mapNotNull { it.activeVersion }.distinct()
    LaunchedEffect(wanted) {
        for (id in wanted) if (id !in versions) optionalRequest { batch.versionName(id) }?.let { versions[id] = it }
    }
    val ready = groups.ready.isNotEmpty() && groups.changing.isEmpty() && (acknowledged || !groups.running)
    ReviewSheet(stringResource(R.string.batch_update_title), batch::dismissReview,
        button = { SheetButton(stringResource(R.string.ws_update), ready) { batch.confirm(BatchReview.Update) } }) {
        if (groups.running) NoteCard(CoderTheme.colors.contentWarning) {
            Text(stringResource(R.string.batch_update_warning), style = CoderTheme.type.listTitle)
            Text(stringResource(R.string.batch_update_warning_detail), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            Row(Modifier.fillMaxWidth().toggleable(acknowledged, role = Role.Checkbox) { acknowledged = it }.heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Checkbox(acknowledged, onCheckedChange = null)
                Text(stringResource(R.string.batch_update_acknowledge), style = CoderTheme.type.listTitle)
            }
        }
        UpdateGroup(R.string.batch_update_ready, R.string.batch_update_ready_detail, groups.ready) { row ->
            Text(stringResource(R.string.batch_update_version, row.build.versionName.orEmpty(), versions[row.activeVersion] ?: "…"),
                style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary)
        }
        UpdateGroup(R.string.batch_update_current, R.string.batch_update_current_detail, groups.current)
        UpdateGroup(R.string.batch_update_dormant, R.string.batch_update_dormant_detail, groups.dormant)
        UpdateGroup(R.string.batch_update_other, R.string.batch_update_other_detail, groups.other)
        if (groups.changing.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            CoderSpinner(label = null)
            Text(stringResource(R.string.batch_update_waiting), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun UpdateGroup(title: Int, detail: Int, rows: List<Workspace>, version: @Composable (Workspace) -> Unit = {}) {
    if (rows.isEmpty()) return
    DetailSection(stringResource(title)) {
        Text(stringResource(detail), Modifier.padding(vertical = 8.dp), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        for (row in rows) {
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            ReviewedRow(row.name, trailing = { WorkspaceStatusBadge(row.build.status) }) { version(row) }
        }
    }
}

@Composable
private fun ReviewedRow(name: String, trailing: @Composable () -> Unit = {}, detail: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f)) {
            Text(name, style = CoderTheme.type.listTitle)
            detail()
        }
        trailing()
    }
}

@Composable
private fun DeleteSheet(batch: WorkspaceBatch, review: BatchReview.Delete, now: Instant) {
    val count = review.rows.size
    val title = pluralStringResource(R.plurals.batch_delete_title, count, count)
    val resources = review.resources
    val total = resources.values.sum()
    val current = batch.current(review)
    val label = when (review.step) {
        0 -> stringResource(R.string.batch_delete_review)
        1 -> pluralStringResource(R.plurals.batch_delete_confirm, count, count)
        else -> stringResource(R.string.batch_delete_submit, title, pluralStringResource(R.plurals.batch_delete_resources, total, total))
    }
    ReviewSheet(title, batch::dismissReview,
        button = { SheetButton(label, current, destructive = review.step == 2) { batch.confirm(review) } }) {
        if (!current) NoteCard(CoderTheme.colors.contentWarning) {
            Text(stringResource(R.string.batch_delete_changed), style = CoderTheme.type.bodySmall)
        } else when (review.step) {
            0 -> {
                Text(stringResource(R.string.batch_delete_warning), style = CoderTheme.type.listTitle, color = CoderTheme.colors.contentDestructive)
                Text(stringResource(R.string.batch_delete_terraform), style = CoderTheme.type.body)
                Text(stringResource(R.string.batch_delete_data), style = CoderTheme.type.body)
            }
            1 -> SettingsGroup {
                review.rows.forEachIndexed { index, row ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    val used = row.lastUsed?.let { relativeTime(it, now) } ?: stringResource(R.string.ws_never)
                    ReviewedRow(row.name) {
                        Text(stringResource(R.string.batch_last_used, row.ownerName, used), style = CoderTheme.type.caption,
                            color = CoderTheme.colors.contentSecondary)
                    }
                }
            }
            else -> {
                Text(pluralStringResource(R.plurals.batch_delete_destroy, count), style = CoderTheme.type.body)
                SettingsGroup { for ((type, number) in resources) Fact(type, number.toString()) }
            }
        }
    }
}
