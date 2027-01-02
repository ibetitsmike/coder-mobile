package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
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
    val mergedPr: Boolean,
    val project: String?,
    // The chat's estimated cost, which only screen readers say here.
    val cost: String? = null,
    // The unpriced request note (ChatCostTooltip) that explains the badge.
    val costNote: String? = null,
    // The root chat has explicit ACL entries (docs/06 section 3.6).
    val shared: Boolean = false,
    val hasOpenQuestion: Boolean = false,
) {
    private val badge: String? @Composable get() = if (status == ChatStatus.RequiresAction) shownChatStatus(status) else null

    /** The row has "Needs you" in front of its text, unless the text already is the question. */
    val needsYou: Boolean @Composable get() = status == ChatStatus.RequiresAction &&
        activity?.startsWith(stringResource(R.string.tool_asked, "").trim()) != true

    val detail: String? get() = activity ?: statusLabel.takeUnless { status == ChatStatus.RequiresAction }

    @Composable
    fun description(): String {
        val label = badge ?: statusLabel
        return listOfNotNull(
            title,
            label,
            project?.let { stringResource(R.string.chat_row_project, it) },
            if (hasOpenQuestion) stringResource(R.string.chat_row_question) else null,
            activity?.takeUnless { it == label || it == statusLabel },
            if (openPr) stringResource(R.string.pull_request_open) else null,
            if (mergedPr) stringResource(R.string.pull_request_merged) else null,
            lineCounts?.text,
            time,
            cost,
            costNote,
            if (unread) stringResource(R.string.chat_row_unread) else null,
            if (shared) stringResource(R.string.chat_row_shared) else null,
        ).joinToString(", ")
    }
}

@Composable
internal fun ChatRow(row: ChatRowData, hasDisclosure: Boolean) {
    val type = CoderTheme.type
    val largeText = LocalDensity.current.fontScale > largeTextScale
    Row(
        Modifier.fillMaxWidth().heightIn(min = 61.dp)
            .padding(start = rowInset, end = if (hasDisclosure) 0.dp else rowInset, top = 10.dp, bottom = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        val line = with(LocalDensity.current) { type.rowTitle.lineHeight.toDp() }
        Box(Modifier.width(20.dp).height(line), contentAlignment = Alignment.Center) { ChatSymbol(row) }
        Column(Modifier.weight(1f)) {
            Text(row.title, style = type.rowTitle, maxLines = if (largeText) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
            if (largeText) FlowRow(horizontalArrangement = Arrangement.spacedBy(detailGap), itemVerticalAlignment = Alignment.CenterVertically) {
                ChatDetails(row, largeText = true)
            } else ChatDetailLine { ChatDetails(row, largeText = false) }
        }
    }
}

private val detailGap = 8.dp

private enum class ChatDetail { Project, Text }

@Composable
private fun ChatDetails(row: ChatRowData, largeText: Boolean) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.listSupporting
    // The text of an error at the largest size could otherwise fill the whole page.
    val lines = if (largeText) 8 else 1
    @Composable
    fun part(icon: Int?, tint: Color, text: AnnotatedString?, modifier: Modifier = Modifier) {
        Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (icon != null) Icon(painterResource(icon), null, Modifier.size(14.dp), tint)
            // A sign stays in front of its number in right to left languages too.
            val direction = if (text === row.lineCounts) TextDirection.Ltr else TextDirection.Unspecified
            if (text != null) Text(text, style = style.copy(textDirection = direction), color = tint, maxLines = lines, overflow = TextOverflow.Ellipsis)
        }
    }
    if (row.needsYou) part(null, colors.contentWarning, AnnotatedString(stringResource(R.string.widget_needs_you)))
    row.project?.let { part(R.drawable.ic_folder, colors.contentSecondary, AnnotatedString(it), Modifier.layoutId(ChatDetail.Project)) }
    when {
        row.openPr -> part(R.drawable.ic_pull_request, colors.contentSuccess, row.lineCounts)
        row.mergedPr -> part(R.drawable.ic_git_merge, colors.gitMerged, row.lineCounts)
        row.lineCounts != null -> part(null, colors.contentSecondary, row.lineCounts)
    }
    if (row.shared) part(R.drawable.ic_shared, colors.contentSecondary, null)
    if (row.hasOpenQuestion) part(R.drawable.ic_tool_question, colors.contentSecondary, null)
    row.detail?.let {
        part(null, if (row.status == ChatStatus.Error) colors.contentDestructive else colors.contentSecondary, AnnotatedString(it),
            Modifier.layoutId(ChatDetail.Text))
    }
}

/** One line in which the text is cut first, then the project. */
@Composable
private fun ChatDetailLine(content: @Composable () -> Unit) = Layout(content) { measurables, constraints ->
    val gap = detailGap.roundToPx()
    val placed = arrayOfNulls<Placeable>(measurables.size)
    var room = constraints.maxWidth + gap
    for ((index, part) in measurables.withIndex().sortedBy { (it.value.layoutId as? ChatDetail)?.ordinal ?: -1 }) {
        if (room <= gap) break
        placed[index] = part.measure(Constraints(maxWidth = room - gap)).also { room -= it.width + gap }
    }
    val height = placed.maxOfOrNull { it?.height ?: 0 } ?: 0
    layout(constraints.maxWidth, height) {
        var x = 0
        for (part in placed.filterNotNull()) {
            part.placeRelative(x, (height - part.height) / 2)
            x += part.width + gap
        }
    }
}

@Composable
private fun ChatSymbol(row: ChatRowData) {
    val own = row.status.working || row.status == ChatStatus.Error || row.status == ChatStatus.Paused
    val blue = CoderTheme.colors.contentLink
    if (row.unread && !own) return Box(Modifier.size(10.dp).background(blue, CircleShape))
    Box {
        ChatStatusSlot(row.status)
        // Nothing else on the row says that it is unread.
        if (row.unread) Box(Modifier.align(Alignment.TopEnd).offset(3.dp, (-3).dp).size(10.dp)
            .background(CoderTheme.colors.surfacePrimary, CircleShape).padding(1.dp).background(blue, CircleShape))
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
        ChatStatus.Running, ChatStatus.Interrupting -> CoderSpinner(tint = colors.contentSecondary)
        ChatStatus.Error -> Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = colors.contentDestructive)
        ChatStatus.Paused -> Icon(painterResource(R.drawable.ic_pause), null, Modifier.size(20.dp), tint = colors.contentWarning)
        ChatStatus.RequiresAction -> Icon(painterResource(R.drawable.ic_agents), null, Modifier.size(20.dp), tint = colors.contentWarning)
        ChatStatus.Waiting -> Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentSecondary)
        is ChatStatus.Unknown -> Unit
    }
}
