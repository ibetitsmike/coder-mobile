package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.delay

internal data class WorkspaceRowData(
    val name: String,
    val template: String,
    val status: BuildStatus,
    val buildError: String?,
    val starting: Boolean,
    val subtitleDate: Instant?,
    val icon: ImageBitmap?,
    val caption: String? = null,
    val highlight: Boolean = false,
    val favorite: Boolean = false,
    val templateLoaded: Boolean = true,
    val stale: Boolean = false,
)

// Keep clock ticks out of the fade target. Only the displayed timestamp matters.
internal fun Workspace.rowData(userId: String, icon: ImageBitmap?, caption: String? = null,
    highlight: Boolean = false, stale: Boolean = false): WorkspaceRowData {
    val starting = !stale && build.status == BuildStatus.Starting && build.initiator == userId && build.created != null
    val failed = build.status == BuildStatus.Failed
    return WorkspaceRowData(
        name = displayName(userId),
        template = template,
        status = build.status,
        buildError = if (failed) build.error else null,
        starting = starting,
        subtitleDate = when {
            failed -> null
            starting -> build.created
            else -> lastUsed
        },
        icon = icon,
        caption = caption,
        highlight = highlight,
        favorite = favorite,
        templateLoaded = templateLoaded,
        stale = stale,
    )
}

internal val narrowWorkspaceRow = 300.dp

@Composable
internal fun WorkspaceRow(row: WorkspaceRowData, now: Instant, modifier: Modifier = Modifier, header: Boolean = false,
    // Too little width for the status at the end of the row.
    narrow: Boolean = false) {
    val colors = CoderTheme.colors
    val largeText = LocalDensity.current.fontScale > largeTextScale
    val stacked = largeText || narrow
    Row(
        modifier.fillMaxWidth().heightIn(min = 72.dp).padding(horizontal = 16.dp, vertical = 10.dp)
            .then(if (header) Modifier.semantics(mergeDescendants = true) {} else Modifier),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.clearAndSetSemantics { }.size(40.dp).background(colors.surfaceSecondary, RoundedCornerShape(6.dp))
                .border(1.dp, colors.borderDefault, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center,
        ) {
            if (row.icon != null) Image(row.icon, null, Modifier.size(28.dp))
            else Text(
                if (row.name.isEmpty()) "" else String(Character.toChars(row.name.codePointAt(0))).uppercase(),
                style = CoderTheme.type.bodySmall.copy(fontWeight = FontWeight.Medium),
                color = colors.contentSecondary,
                maxLines = 1,
            )
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(row.name, Modifier.weight(1f, fill = false), style = CoderTheme.type.listTitle,
                    maxLines = if (largeText || header) 2 else 1, overflow = TextOverflow.Ellipsis)
                if (row.favorite) Icon(painterResource(R.drawable.ic_star), stringResource(R.string.ws_favorite), Modifier.size(14.dp))
                if (!row.templateLoaded) Icon(painterResource(R.drawable.ic_warning), stringResource(R.string.ws_template_unavailable),
                    Modifier.size(14.dp), tint = colors.contentWarning)
            }
            Text(
                row.subtitle(now),
                style = CoderTheme.type.listSupporting,
                color = if (row.status == BuildStatus.Failed) colors.contentDestructive else colors.contentSecondary,
                maxLines = if (largeText || header) 2 else 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (stacked) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(5.dp),
                itemVerticalAlignment = Alignment.CenterVertically) { Trailing(row.status, row.caption, row.highlight, row.stale) }
        }
        if (!stacked) Column(verticalArrangement = Arrangement.spacedBy(5.dp), horizontalAlignment = Alignment.End) {
            Trailing(row.status, row.caption, row.highlight, row.stale)
        }
    }
}

@Composable
private fun Trailing(status: BuildStatus, caption: String?, highlight: Boolean, stale: Boolean) {
    WorkspaceStatusBadge(status, stale = stale)
    if (caption != null) {
        Text(
            caption,
            style = CoderTheme.type.caption,
            color = if (highlight) CoderTheme.colors.contentLink else CoderTheme.colors.contentSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun WorkspaceStatusBadge(status: BuildStatus, stale: Boolean = false) {
    StatusBadge(status, workspaceBadge(status), running = status == BuildStatus.Running, stale = stale)
}

@Composable
internal fun BuildJobBadge(status: BuildStatus) {
    val badge = when (status) {
        BuildStatus.Succeeded -> WorkspaceBadge.Green
        BuildStatus.Failed -> WorkspaceBadge.Red
        BuildStatus.Pending, BuildStatus.Running, BuildStatus.Canceling -> WorkspaceBadge.Sky
        else -> WorkspaceBadge.Neutral
    }
    StatusBadge(status, badge, running = false)
}

@Composable
private fun StatusBadge(status: BuildStatus, badge: WorkspaceBadge, running: Boolean, stale: Boolean = false) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(6.dp)
    val (content, surface, border) = when (badge) {
        WorkspaceBadge.Green -> Triple(colors.badgeGreenContent, colors.badgeGreenSurface, colors.badgeGreenBorder)
        WorkspaceBadge.Sky -> Triple(colors.badgeSkyContent, colors.badgeSkySurface, colors.badgeSkyBorder)
        WorkspaceBadge.Orange -> Triple(colors.contentWarning, colors.badgeOrangeSurface, colors.badgeOrangeBorder)
        WorkspaceBadge.Red -> Triple(colors.badgeRedContent, colors.badgeRedSurface, colors.badgeRedBorder)
        WorkspaceBadge.Neutral -> Triple(colors.contentSecondary, colors.surfaceSecondary, colors.borderDefault)
    }
    Row(
        Modifier.heightIn(min = 24.dp).background(surface, shape).border(1.dp, border, shape)
            .padding(horizontal = 6.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (running) Box(Modifier.size(6.dp).background(content, CircleShape))
        if (!stale && status.changing && status != BuildStatus.Pending) {
            CoderSpinner(size = 10.dp, tint = content, label = null)
        }
        Text(status.label?.let { stringResource(it) } ?: status.wire, style = CoderTheme.type.caption, color = content, maxLines = 1)
    }
}

private enum class WorkspaceBadge { Green, Sky, Orange, Red, Neutral }

private fun workspaceBadge(status: BuildStatus) = when (status) {
    BuildStatus.Running -> WorkspaceBadge.Green
    BuildStatus.Starting, BuildStatus.Stopping, BuildStatus.Pending -> WorkspaceBadge.Sky
    BuildStatus.Deleting, BuildStatus.Deleted -> WorkspaceBadge.Orange
    BuildStatus.Failed -> WorkspaceBadge.Red
    BuildStatus.Stopped, BuildStatus.Canceling, BuildStatus.Canceled, BuildStatus.Succeeded, is BuildStatus.Unknown ->
        WorkspaceBadge.Neutral
}

internal val BuildStatus.label: Int? get() = when (this) {
    BuildStatus.Succeeded -> R.string.ws_job_succeeded
    BuildStatus.Running -> R.string.conversation_running
    BuildStatus.Starting -> R.string.workspace_status_starting
    BuildStatus.Stopping -> R.string.workspace_status_stopping
    BuildStatus.Stopped -> R.string.workspace_status_stopped
    BuildStatus.Failed -> R.string.workspace_status_failed
    BuildStatus.Pending -> R.string.workspace_status_pending
    BuildStatus.Canceling -> R.string.workspace_status_canceling
    BuildStatus.Canceled -> R.string.workspace_status_canceled
    BuildStatus.Deleting -> R.string.workspace_status_deleting
    BuildStatus.Deleted -> R.string.workspace_status_deleted
    is BuildStatus.Unknown -> null
}

internal fun Workspace.displayName(userId: String) = if (ownerId == userId) name else "$ownerName/$name"

@Composable
private fun WorkspaceRowData.subtitle(now: Instant): String {
    if (status == BuildStatus.Failed) return buildError ?: stringResource(R.string.ws_build_failed)
    val date = subtitleDate ?: return template
    val clock = if (starting && startupClockWindow(date, now)) startupClock(date) else now
    val elapsed = Duration.between(date, clock)
    val minutes = elapsed.toMinutes()
    return when {
        starting && minutes < 1 -> stringResource(R.string.ws_started, template, stringResource(R.string.ws_seconds, elapsed.seconds.coerceAtLeast(0)))
        minutes < 1 -> stringResource(R.string.ws_used_now, template)
        elapsed.toDays() >= 36525 -> stringResource(R.string.ws_used_date, template, stringResource(R.string.ws_never))
        minutes >= 10080 -> stringResource(R.string.ws_used_date, template, relativeTime(date, clock))
        else -> stringResource(if (starting) R.string.ws_started else R.string.ws_used, template, relativeTime(date, clock))
    }
}

internal fun startupClockWindow(created: Instant, now: Instant): Boolean =
    Duration.between(created, now).seconds in -59..59

// The screen's minute clock is too coarse for a just-started build. Keep faster ticks local to its row.
@Composable
private fun startupClock(created: Instant): Instant {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val current by produceState(Instant.now(), created, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                value = Instant.now()
                val age = Duration.between(created, value)
                if (age.seconds >= 60) break
                delay(1_000L - age.nano / 1_000_000)
            }
        }
    }
    return current
}
