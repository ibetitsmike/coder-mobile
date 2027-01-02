package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import java.time.Duration
import java.time.Instant

internal data class WorkspaceRowData(
    val name: String,
    val template: String,
    val status: BuildStatus,
    val buildError: String?,
    /** When this user started the build that runs. */
    val started: Instant?,
    val lastUsed: Instant?,
    val icon: ImageBitmap?,
    val note: Int? = null,
    val favorite: Boolean = false,
    val templateLoaded: Boolean = true,
    val stale: Boolean = false,
)

// Keep clock ticks out of the fade target. Only the displayed timestamp matters.
internal fun Workspace.rowData(userId: String, icon: ImageBitmap?, stale: Boolean = false): WorkspaceRowData {
    val starting = !stale && build.status == BuildStatus.Starting && build.initiator == userId
    val failed = build.status == BuildStatus.Failed
    return WorkspaceRowData(
        name = displayName(userId),
        template = template,
        status = build.status,
        buildError = if (failed) build.error else null,
        started = if (starting) build.created else null,
        lastUsed = lastUsed,
        icon = icon,
        note = when {
            dormant -> R.string.ws_dormant
            outdated -> R.string.ws_filter_outdated
            else -> null
        },
        favorite = favorite,
        templateLoaded = templateLoaded,
        stale = stale,
    )
}

/** [onChat] opens the agent chat of the workspace. */
@Composable
internal fun WorkspaceRow(row: WorkspaceRowData, now: Instant, modifier: Modifier = Modifier, header: Boolean = false,
    onChat: (() -> Unit)? = null) {
    val colors = CoderTheme.colors
    val largeText = LocalDensity.current.fontScale > largeTextScale
    val description = row.description(now)
    Row(
        modifier.fillMaxWidth().heightIn(min = 61.dp).padding(start = rowInset, end = if (onChat == null) rowInset else rowInset - 4.dp)
            .padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).clearAndSetSemantics { contentDescription = description },
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            val shape = RoundedCornerShape(6.dp)
            Box(Modifier.size(40.dp).background(colors.surfaceSecondary, shape).border(1.dp, colors.borderDefault, shape),
                contentAlignment = Alignment.Center) {
                if (row.icon != null) Image(row.icon, null, Modifier.size(24.dp))
                else Text(row.template.ifEmpty { row.name }.take(2).uppercase(), style = CoderTheme.type.bodySmall.copy(fontWeight = FontWeight.Medium),
                    color = colors.contentSecondary, maxLines = 1)
            }
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(row.name, Modifier.weight(1f, fill = false), style = CoderTheme.type.rowTitle,
                        maxLines = if (largeText) Int.MAX_VALUE else if (header) 2 else 1, overflow = TextOverflow.Ellipsis)
                    if (row.favorite) Icon(painterResource(R.drawable.ic_star), null, Modifier.size(14.dp))
                    if (!row.templateLoaded) Icon(painterResource(R.drawable.ic_warning), null, Modifier.size(14.dp), tint = colors.contentWarning)
                }
                StatusLine(row, now, largeText)
            }
        }
        if (onChat != null) {
            val shape = RoundedCornerShape(6.dp)
            Box(Modifier.size(44.dp).clip(shape).clickable(role = Role.Button, onClick = onChat), contentAlignment = Alignment.Center) {
                Box(Modifier.size(36.dp).border(1.dp, colors.borderDefault, shape), contentAlignment = Alignment.Center) {
                    Icon(painterResource(R.drawable.ic_chats), stringResource(R.string.ws_open_chat_of, row.name),
                        Modifier.size(18.dp), tint = colors.contentSecondary)
                }
            }
        }
    }
}

@Composable
private fun StatusLine(row: WorkspaceRowData, now: Instant, wraps: Boolean) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.listSupporting
    val badge = badgeColors(workspaceBadge(row.status))
    val content = if (row.status == BuildStatus.Running) colors.contentSuccess else badge.content
    val used = row.lastUsed?.takeIf { row.status != BuildStatus.Running && !row.status.changing }
    // Each part ends with its dot, so that a line never starts with one.
    fun dot(more: Boolean) = if (more) " ·" else ""
    @Composable
    fun text(text: String, modifier: Modifier = Modifier) = Text(text, modifier, style = style, color = colors.contentSecondary,
        maxLines = if (wraps) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
    val parts: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(16.dp).background(badge.surface, CircleShape), contentAlignment = Alignment.Center) {
                val works = !row.stale && row.status.changing && row.status != BuildStatus.Pending && row.status != BuildStatus.Starting
                if (works) CoderSpinner(size = 10.dp, tint = content, label = null)
                else Box(Modifier.size(8.dp).background(content, CircleShape))
            }
            Text(row.status.text(), Modifier.padding(start = 6.dp), style = style.copy(fontWeight = FontWeight.Medium), color = content)
            text(dot(used != null || row.note != null))
        }
        if (used != null) text(shortAge(used, now) + dot(row.note != null))
        if (row.note == R.string.ws_filter_outdated) OutdatedNote { text(stringResource(row.note)) }
        else if (row.note != null) text(stringResource(row.note))
    }
    if (wraps) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically) { parts() }
    else Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) { parts() }
}

/** The word leaves before it is cut, and its sign stays. */
@Composable
private fun OutdatedNote(word: @Composable () -> Unit) = Layout({
    word()
    Icon(painterResource(R.drawable.ic_info), null, Modifier.size(14.dp), tint = CoderTheme.colors.contentSecondary)
}) { (word, sign), constraints ->
    val icon = sign.measure(Constraints())
    val gap = 4.dp.roundToPx()
    val text = if (word.maxIntrinsicWidth(Constraints.Infinity) + gap + icon.width <= constraints.maxWidth) word.measure(Constraints()) else null
    val start = if (text == null) 0 else text.width + gap
    val height = maxOf(icon.height, text?.height ?: 0)
    layout(start + icon.width, height) {
        text?.placeRelative(0, (height - text.height) / 2)
        icon.placeRelative(start, (height - icon.height) / 2)
    }
}

/** How long ago, as "5hr" or "12d". After a month it is the date. */
@Composable
internal fun shortAge(date: Instant, now: Instant): String {
    val elapsed = Duration.between(date, now)
    return when {
        elapsed.neverUsed -> stringResource(R.string.ws_never)
        elapsed.toHours() in 1..23 -> stringResource(R.string.ws_hours, elapsed.toHours())
        elapsed.toDays() in 7..30 -> stringResource(R.string.chat_days, elapsed.toDays())
        else -> relativeTime(date, now)
    }
}

// A workspace that nobody used has the year 1.
private val Duration.neverUsed get() = toDays() >= 36525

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
    val shape = RoundedCornerShape(6.dp)
    val (content, surface, border) = badgeColors(badge)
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
        Text(status.text(), style = CoderTheme.type.caption, color = content, maxLines = 1)
    }
}

@Composable
private fun BuildStatus.text(): String = label?.let { stringResource(it) } ?: wire

private data class BadgeColors(val content: Color, val surface: Color, val border: Color)

@Composable
private fun badgeColors(badge: WorkspaceBadge): BadgeColors {
    val colors = CoderTheme.colors
    return when (badge) {
        WorkspaceBadge.Green -> BadgeColors(colors.badgeGreenContent, colors.badgeGreenSurface, colors.badgeGreenBorder)
        WorkspaceBadge.Sky -> BadgeColors(colors.badgeSkyContent, colors.badgeSkySurface, colors.badgeSkyBorder)
        WorkspaceBadge.Orange -> BadgeColors(colors.contentWarning, colors.badgeOrangeSurface, colors.badgeOrangeBorder)
        WorkspaceBadge.Red -> BadgeColors(colors.badgeRedContent, colors.badgeRedSurface, colors.badgeRedBorder)
        WorkspaceBadge.Neutral -> BadgeColors(colors.contentSecondary, colors.surfaceSecondary, colors.borderDefault)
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

/** What the row shows, and the template, the last use and a build's error, which it does not. */
@Composable
private fun WorkspaceRowData.description(now: Instant): String = listOfNotNull(
    name,
    if (favorite) stringResource(R.string.ws_favorite) else null,
    status.text(),
    subtitle(now),
    note?.let { stringResource(it) },
    if (templateLoaded) null else stringResource(R.string.ws_template_unavailable),
).joinToString(", ")

@Composable
private fun WorkspaceRowData.subtitle(now: Instant): String {
    if (status == BuildStatus.Failed) return "$template, " + (buildError ?: stringResource(R.string.ws_build_failed))
    val date = started ?: lastUsed ?: return template
    val elapsed = Duration.between(date, now)
    return when {
        started == null && elapsed.toMinutes() < 1 -> stringResource(R.string.ws_used_now, template)
        elapsed.neverUsed -> stringResource(R.string.ws_used_date, template, stringResource(R.string.ws_never))
        elapsed.toDays() >= 7 -> stringResource(R.string.ws_used_date, template, relativeTime(date, now))
        else -> stringResource(if (started != null) R.string.ws_started else R.string.ws_used, template, relativeTime(date, now))
    }
}
