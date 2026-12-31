package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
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
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale

internal data class ChatRowData(
    val title: String,
    val status: ChatStatus,
    val statusLabel: String,
    val activity: String?,
    val time: String,
    val unread: Boolean,
    val lineCounts: AnnotatedString?,
    val openPr: Boolean,
    // The chat's estimated cost, on screens the deployment prices it (screen 16).
    val cost: String? = null,
    // The unpriced request note (ChatCostTooltip) that explains the badge.
    val costNote: String? = null,
    // The root chat has explicit ACL entries (docs/06 section 3.6).
    val shared: Boolean = false,
    val hasOpenQuestion: Boolean = false,
) {
    @Composable
    fun badge(): String? = if (status == ChatStatus.RequiresAction) shownChatStatus(status) else null

    @Composable
    fun description(): String {
        val label = badge() ?: statusLabel
        return listOfNotNull(
            title,
            label,
            if (hasOpenQuestion) stringResource(R.string.chat_row_question) else null,
            activity?.takeUnless { it == label || it == statusLabel },
            if (openPr) stringResource(R.string.pull_request_open) else null,
            time,
            cost,
            costNote,
            if (unread) stringResource(R.string.chat_row_unread) else lineCounts?.text,
            if (shared) stringResource(R.string.chat_row_shared) else null,
        ).joinToString(", ")
    }
}

@Composable
internal fun ChatRow(row: ChatRowData, pane: Boolean, hasDisclosure: Boolean) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val largeText = LocalDensity.current.fontScale > largeTextScale
    val errored = row.status == ChatStatus.Error
    val inset = if (pane) 12.dp else 16.dp

    Row(
        Modifier.fillMaxWidth().heightIn(min = 64.dp)
            .padding(start = inset, end = if (hasDisclosure) 0.dp else inset, top = 10.dp, bottom = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(if (pane) 12.dp else 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(24.dp),
            contentAlignment = Alignment.Center,
        ) {
            ChatStatusSlot(row.status)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.title, style = type.listTitle, maxLines = if (largeText) 2 else 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (row.hasOpenQuestion) {
                    Icon(
                        painterResource(R.drawable.ic_tool_question),
                        null,
                        Modifier.size(14.dp),
                        colors.contentSecondary,
                    )
                }
                if (row.openPr) {
                    Icon(
                        painterResource(R.drawable.ic_pull_request),
                        null,
                        Modifier.size(14.dp),
                        colors.contentSuccess,
                    )
                }
                Text(
                    row.activity ?: row.statusLabel,
                    Modifier.weight(1f, fill = false),
                    style = type.listSupporting,
                    color = if (errored) colors.contentDestructive else colors.contentSecondary,
                    maxLines = if (largeText) 2 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (row.cost != null) {
                    Text(row.cost, style = type.mono, color = colors.contentSecondary, maxLines = 1)
                    if (row.costNote != null) Icon(painterResource(R.drawable.ic_error), null, Modifier.size(11.dp), colors.contentWarning)
                }
            }
            if (largeText) Trailing(row, largeText = true)
        }
        if (!largeText) Trailing(row)
    }
}

@Composable
private fun Trailing(row: ChatRowData, largeText: Boolean = false) {
    val colors = CoderTheme.colors
    val caption = CoderTheme.type.caption
    val badge = row.badge()
    Column(horizontalAlignment = if (largeText) Alignment.Start else Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (badge != null) RowMarker(row)
            Text(row.time, style = caption, color = colors.contentSecondary)
        }
        // The shared icon sits beside the marker at the bottom of the right
        // column (ChatTreeNode.tsx:386-391, docs/06 section 3.6).
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (row.shared) {
                Icon(painterResource(R.drawable.ic_shared), stringResource(R.string.chat_row_shared),
                    Modifier.size(14.dp), tint = colors.contentSecondary)
            }
            if (badge != null) {
                Surface(shape = RoundedCornerShape(6.dp), color = colors.badgeOrangeSurface,
                    border = BorderStroke(1.dp, colors.badgeOrangeBorder)) {
                    Text(badge, style = caption, color = colors.contentWarning,
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 4.dp))
                }
            } else RowMarker(row)
        }
    }
}

@Composable
private fun RowMarker(row: ChatRowData) {
    when {
        row.unread -> Box(Modifier.size(8.dp).background(CoderTheme.colors.contentLink, CircleShape))
        row.lineCounts != null -> Text(row.lineCounts, style = CoderTheme.type.mono)
    }
}

@Composable
internal fun chatStatus(status: ChatStatus): String? {
    return when (status) {
        ChatStatus.Running, ChatStatus.Interrupting -> stringResource(R.string.working)
        ChatStatus.Error -> stringResource(R.string.error)
        ChatStatus.Paused -> stringResource(R.string.chat_row_paused)
        ChatStatus.RequiresAction -> stringResource(R.string.chat_row_requires_action)
        ChatStatus.Waiting -> stringResource(R.string.chat_row_idle)
        is ChatStatus.Unknown -> null
    }
}

/** The status of one chat. Filters and headings use the web's "Requires action" instead. */
@Composable
internal fun shownChatStatus(status: ChatStatus): String? =
    if (status == ChatStatus.RequiresAction) stringResource(R.string.widget_needs_you) else chatStatus(status)

@Composable
internal fun ChatStatusSlot(status: ChatStatus) {
    val colors = CoderTheme.colors
    when (status) {
        ChatStatus.Running, ChatStatus.Interrupting -> CoderSpinner()
        ChatStatus.Error -> Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = colors.contentDestructive)
        ChatStatus.Paused -> Icon(painterResource(R.drawable.ic_pause), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        ChatStatus.RequiresAction -> Icon(painterResource(R.drawable.ic_agents), null, Modifier.size(20.dp), tint = colors.contentPrimary)
        ChatStatus.Waiting -> Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        is ChatStatus.Unknown -> Unit
    }
}
