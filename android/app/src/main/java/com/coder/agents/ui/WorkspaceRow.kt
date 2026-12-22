package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import com.coder.agents.workspaces.Workspace
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.delay

internal data class WorkspaceRowData(
    val name: String,
    val template: String,
    val status: String,
    val buildError: String?,
    val starting: Boolean,
    val subtitleDate: Instant?,
    val icon: ImageBitmap?,
    val caption: String? = null,
    val highlight: Boolean = false,
    val favorite: Boolean = false,
)

// Keep clock ticks out of the fade target. Only the displayed timestamp matters.
internal fun Workspace.rowData(userId: String, icon: ImageBitmap?, caption: String? = null,
    highlight: Boolean = false): WorkspaceRowData {
    val starting = build.status == "starting" && build.initiator == userId && build.created != null
    val failed = build.status == "failed"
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
    )
}

@Composable
internal fun WorkspaceRow(row: WorkspaceRowData, now: Instant, modifier: Modifier = Modifier, header: Boolean = false) {
    val colors = CoderTheme.colors
    val largeText = LocalDensity.current.fontScale > largeTextScale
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
            }
            Text(
                row.subtitle(now),
                style = CoderTheme.type.listSupporting,
                color = if (row.status == "failed") colors.contentDestructive else colors.contentSecondary,
                maxLines = if (largeText || header) 2 else 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (largeText) Trailing(row.status, row.caption, row.highlight)
        }
        if (!largeText) Trailing(row.status, row.caption, row.highlight)
    }
}

@Composable
private fun Trailing(status: String, caption: String?, highlight: Boolean) {
    Column(verticalArrangement = Arrangement.spacedBy(5.dp), horizontalAlignment = Alignment.End) {
        WorkspaceStatusBadge(status)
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
}

@Composable
internal fun WorkspaceStatusBadge(status: String) {
    StatusBadge(status, workspaceBadge(status), running = status == "running")
}

@Composable
internal fun BuildJobBadge(status: String) {
    val badge = when (status) {
        "succeeded" -> WorkspaceBadge.Green
        "failed" -> WorkspaceBadge.Red
        "pending", "running", "canceling" -> WorkspaceBadge.Sky
        else -> WorkspaceBadge.Neutral
    }
    StatusBadge(status, badge, running = false)
}

@Composable
private fun StatusBadge(status: String, badge: WorkspaceBadge, running: Boolean) {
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
        if (status == "starting" || status == "stopping" || status == "canceling" || status == "deleting") {
            CoderSpinner(size = 10.dp, tint = content, label = null)
        }
        val res = workspaceStatusRes(status)
        Text(if (res == 0) status else stringResource(res), style = CoderTheme.type.caption, color = content, maxLines = 1)
    }
}

private enum class WorkspaceBadge { Green, Sky, Orange, Red, Neutral }

private fun workspaceBadge(status: String) = when (status) {
    "running" -> WorkspaceBadge.Green
    "starting", "stopping", "pending" -> WorkspaceBadge.Sky
    "deleting", "deleted" -> WorkspaceBadge.Orange
    "failed" -> WorkspaceBadge.Red
    else -> WorkspaceBadge.Neutral
}

internal fun workspaceStatusRes(status: String) = when (status) {
    "succeeded" -> R.string.ws_job_succeeded
    "running" -> R.string.conversation_running
    "starting" -> R.string.workspace_status_starting
    "stopping" -> R.string.workspace_status_stopping
    "stopped" -> R.string.workspace_status_stopped
    "failed" -> R.string.workspace_status_failed
    "pending" -> R.string.workspace_status_pending
    "canceling" -> R.string.workspace_status_canceling
    "canceled" -> R.string.workspace_status_canceled
    "deleting" -> R.string.workspace_status_deleting
    "deleted" -> R.string.workspace_status_deleted
    else -> 0
}

internal fun Workspace.displayName(userId: String) = if (ownerId == userId) name else "$ownerName/$name"

@Composable
private fun WorkspaceRowData.subtitle(now: Instant): String {
    if (status == "failed") return buildError ?: stringResource(R.string.ws_build_failed)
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
