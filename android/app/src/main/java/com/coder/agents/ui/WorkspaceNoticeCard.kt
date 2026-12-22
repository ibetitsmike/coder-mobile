package com.coder.agents.ui

import android.content.Context
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.NoticeAction
import com.coder.agents.workspaces.NoticeBody
import com.coder.agents.workspaces.NoticeFormat
import com.coder.agents.workspaces.NoticeSeverity
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceNotice
import com.coder.agents.workspaces.WorkspaceNoticeData
import com.coder.agents.workspaces.WorkspaceNotices
import java.time.Instant
import kotlinx.coroutines.delay

// Resolves the notice strings with the page's resources, the way the rest of
// the app formats them.
internal fun noticeFormat(context: Context) = NoticeFormat { id, args ->
    context.getString(id, *args.toTypedArray())
}

// The workspace page's notice cards, warnings first (DECISIONS P26). Each
// card carries the page's own action for its state, disabled while a build
// action runs.
@Composable
internal fun WorkspaceNoticesView(
    row: Workspace,
    data: WorkspaceNoticeData,
    canUpdate: Boolean,
    busy: Boolean,
    now: Instant,
    onCommand: (WorkspaceAction) -> Unit,
) {
    val context = LocalContext.current
    val format = remember(context) { noticeFormat(context) }
    // The queued build's notice appears once the build has waited five
    // seconds, and hides at once when the build leaves the queue.
    var pending by remember(row.build.id) { mutableStateOf(false) }
    LaunchedEffect(row.build.id, row.build.created) {
        pending = false
        val remaining = WorkspaceNotices.pendingRemaining(row, Instant.now()) ?: return@LaunchedEffect
        if (remaining > 0) delay((remaining * 1000).toLong())
        pending = true
    }
    val notices = WorkspaceNotices.notices(
        workspace = row,
        data = data,
        showsPending = pending,
        canUpdateWorkspace = canUpdate,
        now = now,
        format = format,
    )
    if (notices.isEmpty()) return
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (notice in notices) NoticeCard(notice, busy, onCommand)
    }
}

@Composable
private fun NoticeCard(notice: WorkspaceNotice, busy: Boolean, onCommand: (WorkspaceAction) -> Unit) {
    val colors = CoderTheme.colors
    val warning = notice.severity == NoticeSeverity.Warning
    val tint = if (warning) colors.contentWarning else colors.contentLink
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = colors.surfacePrimary,
        border = BorderStroke(1.dp, tint.copy(alpha = 0.5f))) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val icon = if (warning) R.drawable.ic_error else R.drawable.ic_info
            Icon(painterResource(icon), null, Modifier.size(24.dp), tint = tint)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(notice.title, Modifier.semantics { heading() }, style = CoderTheme.type.listTitle)
                when (val body = notice.body) {
                    is NoticeBody.Text -> Text(body.text, style = CoderTheme.type.bodySmall,
                        color = colors.contentSecondary)
                    is NoticeBody.Markdown -> ClampedNoticeMarkdown(body.source)
                    null -> {}
                }
                notice.footnote?.let {
                    Text(it, style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
                }
                if (notice.actions.isNotEmpty()) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        notice.actions.forEachIndexed { index, action ->
                            NoticeButton(action, busy, onCommand, filled = index == 0)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NoticeButton(
    action: NoticeAction,
    busy: Boolean,
    onCommand: (WorkspaceAction) -> Unit,
    filled: Boolean,
) {
    val colors = CoderTheme.colors
    val (label, icon) = when (action) {
        is NoticeAction.Command -> when (action.action) {
            WorkspaceAction.Update -> stringResource(R.string.ws_update) to R.drawable.ic_notice_update
            WorkspaceAction.Restart -> stringResource(R.string.ws_restart) to R.drawable.ic_git_refresh
            else -> stringResource(R.string.ws_activate) to R.drawable.ic_notice_bolt
        }
        is NoticeAction.Troubleshooting -> stringResource(R.string.notice_troubleshooting) to R.drawable.ic_external
    }
    val open = LocalContext.current
    val click = {
        when (action) {
            is NoticeAction.Command -> onCommand(action.action)
            is NoticeAction.Troubleshooting -> open.openWebLink(action.url)
        }
    }
    val content: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(painterResource(icon), null, Modifier.size(16.dp))
            Text(label, style = CoderTheme.type.button, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    // While a build action runs its command buttons wait for it.
    val enabled = !busy || action !is NoticeAction.Command
    if (filled) Button(onClick = click, enabled = enabled) { content() }
    else OutlinedButton(onClick = click, enabled = enabled) { content() }
}

// A template's Markdown message, clamped to about three lines with More and
// Less when it runs longer (WorkspaceNoticeCard.swift).
@Composable
private fun ClampedNoticeMarkdown(source: String) {
    var expanded by rememberSaveable(source) { mutableStateOf(false) }
    var overflows by remember(source) { mutableStateOf(false) }
    val clamp = with(LocalDensity.current) { 66.dp.toPx().toInt() }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        NoticeMarkdownHeight(source, if (expanded) Constraints.Infinity else clamp) {
            overflows = it
        }
        if (overflows) {
            TextButton(onClick = { expanded = !expanded }) {
                Text(stringResource(if (expanded) R.string.notice_less else R.string.notice_more),
                    style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentLink)
            }
        }
    }
}

@Composable
private fun NoticeMarkdownHeight(source: String, maxHeight: Int, onOverflow: (Boolean) -> Unit) {
    Layout(content = { MessageMarkdown(source, secondary = true) }, modifier = Modifier.clipToBounds()) {
        measurables, constraints ->
        val measurable = measurables.single()
        val full = measurable.measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
        val shown = if (full.height <= maxHeight || maxHeight == Constraints.Infinity) full
        else measurable.measure(constraints.copy(minHeight = 0, maxHeight = maxHeight))
        onOverflow(full.height > maxHeight + 1 && maxHeight != Constraints.Infinity)
        layout(constraints.maxWidth, shown.height) { shown.place(0, 0) }
    }
}
