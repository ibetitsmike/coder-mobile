package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun QueuedMessages(view: ConversationView, onChange: (QueueChange) -> Unit) {
    val history = view.history ?: return
    val rows = if (view.composer.pending == Submission.Send) {
        // This pending draft is still visible in the locked field.
        history.shownQueue.filterNot { it.id == history.pending.nextId + 1 }
    } else history.shownQueue
    val editingId = view.composer.editing?.queueId
    if (rows.isEmpty()) return
    Column(
        Modifier.fillMaxWidth()
            .heightIn(max = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } * 0.4f)
            .verticalScroll(rememberScrollState()),
    ) {
        val underEdit = rows.indexOfFirst { it.editing || it.id == editingId }
        val editSteer = underEdit >= 0 && rows[underEdit].behavior == "steer"
        for (behavior in listOf("steer", "queue")) {
            for ((index, row) in rows.withIndex()) {
                if (row.behavior != behavior) continue
                val waiting = when {
                    underEdit < 0 -> null
                    index > underEdit -> R.string.queue_waiting_above
                    index < underEdit && editSteer -> R.string.queue_waiting_below
                    else -> null
                }
                QueuedRow(view, row, index == underEdit, waiting, onChange)
            }
        }
    }
}

@Composable
private fun QueuedRow(
    view: ConversationView,
    row: QueuedMessage,
    editing: Boolean,
    waiting: Int?,
    onChange: (QueueChange) -> Unit,
) {
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth().padding(start = 12.dp, end = 2.dp, top = 4.dp, bottom = 4.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                QueuedPreviewText(row.content, Modifier.fillMaxWidth())
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ComposerBadge(stringResource(if (row.behavior == "steer") R.string.queue_lane_steer else R.string.queue_lane_after_turn), null)
                    if (editing) ComposerBadge(stringResource(R.string.queue_editing), stringResource(R.string.queue_editing_note))
                    else if (waiting != null) ComposerBadge(stringResource(R.string.queue_waiting), stringResource(waiting))
                    if (view.promoteHead?.id == row.id) Text(stringResource(R.string.queue_hint), style = CoderTheme.type.caption)
                }
            }
            Row {
                QueueActions(view, row, editing, onChange)
            }
        }
        val refs = row.content.blocks.filterIsInstance<MessageBlock.Reference>()
        val files = refs.count { it.type == "file" || it.type == "workspace-file-reference" }
        if (files > 0) Text(pluralStringResource(R.plurals.queue_files, files, files), style = CoderTheme.type.caption)
        for (notice in refs.filter { it.type == "hook-notice" }) {
            Text(stringResource(R.string.queue_notice, notice.label), style = CoderTheme.type.caption)
        }
    }
    HorizontalDivider(color = colors.borderDefault)
}

@Composable
private fun QueueActions(view: ConversationView, row: QueuedMessage, editing: Boolean, onChange: (QueueChange) -> Unit) {
    val canEdit = view.editable && view.canChangeQueue && view.composer.draft.files.none { it.uploading }
    val paused = view.status == ChatStatus.Paused
    val editBlocked = paused && !editing && view.history?.shownQueue?.any { it.editing } == true
    val pending = row.id.isPendingId()
    if (editing && canEdit) {
        QueuedAction(
            icon = R.drawable.ic_back,
            description = stringResource(if (paused) R.string.queue_cancel_edit_paused else R.string.queue_cancel_edit),
            enabled = !pending,
            onClick = { onChange(QueueChange.Edit(row.id, false)) },
        )
    }
    if (canEdit && row.id != view.composer.editing?.queueId && row.draft != null) {
        QueuedAction(
            icon = R.drawable.ic_queue_edit,
            description = stringResource(when {
                pending -> R.string.queue_pending
                editBlocked -> R.string.queue_edit_blocked
                else -> R.string.queue_edit
            }),
            enabled = !pending && !editBlocked,
            onClick = { onChange(QueueChange.Edit(row.id, true)) },
        )
    }
    if (view.canManageQueue && row.behavior != "steer") {
        QueuedAction(
            icon = R.drawable.ic_back,
            description = stringResource(if (pending) R.string.queue_pending else R.string.queue_send_now),
            enabled = !pending,
            rotation = 90f,
            onClick = { onChange(QueueChange.Promote(row.id)) },
        )
    }
    if (view.canManageQueue) {
        QueuedAction(
            icon = R.drawable.ic_queue_remove,
            description = stringResource(if (pending) R.string.queue_pending else R.string.queue_remove),
            enabled = !pending,
            destructive = true,
            onClick = { onChange(QueueChange.Delete(row.id)) },
        )
    }
}

@Composable
private fun QueuedPreviewText(content: MessageContent, modifier: Modifier = Modifier) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val preview = queuedPreview(content)
    if (preview.parts.isEmpty()) {
        Text(
            stringResource(R.string.queue_empty),
            style = type.caption,
            color = colors.contentSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = modifier,
        )
        return
    }
    val chipStyle = SpanStyle(background = colors.surfaceTertiary, color = colors.contentSecondary)
    Text(
        buildAnnotatedString {
            preview.parts.forEachIndexed { index, part ->
                if (index > 0) append(" ")
                when (part) {
                    is QueuePreviewPart.Chip -> withStyle(chipStyle) { append(" ${part.label} ") }
                    is QueuePreviewPart.Text -> append(part.value)
                }
            }
            if (preview.truncated) append("\u2026")
        },
        style = type.caption,
        color = colors.contentSecondary,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier,
    )
}

@Composable
internal fun ComposerBadge(label: String, note: String?) {
    val colors = CoderTheme.colors
    Text(
        label,
        style = CoderTheme.type.caption,
        color = colors.contentSecondary,
        modifier = Modifier
            .heightIn(min = 24.dp)
            .background(colors.surfaceSecondary, RoundedCornerShape(6.dp))
            .border(1.dp, colors.borderDefault, RoundedCornerShape(6.dp))
            .padding(horizontal = 6.dp, vertical = 3.dp)
            .then(if (note == null) Modifier else Modifier.semantics { contentDescription = note }),
    )
}

@Composable
private fun QueuedAction(
    icon: Int,
    description: String,
    enabled: Boolean,
    destructive: Boolean = false,
    rotation: Float = 0f,
    onClick: () -> Unit,
) {
    val colors = CoderTheme.colors
    IconButton(onClick = onClick, enabled = enabled) {
        Icon(
            painterResource(icon), description,
            Modifier.size(20.dp).graphicsLayer { rotationZ = rotation },
            tint = if (enabled && destructive) colors.contentDestructive else colors.contentSecondary,
        )
    }
}

internal sealed interface QueuePreviewPart {
    data class Text(val value: String) : QueuePreviewPart
    data class Chip(val label: String) : QueuePreviewPart
}

internal data class QueuePreview(val parts: List<QueuePreviewPart>, val truncated: Boolean)

internal fun queuedPreview(content: MessageContent): QueuePreview {
    val candidates = ArrayList<QueuePreviewPart>()
    for (block in content.blocks) {
        when (block) {
            is MessageBlock.Text -> {
                if (block.reasoning) continue
                if (block.value.trim().isNotEmpty() || (candidates.isNotEmpty() && block.value.contains('\n'))) {
                    candidates.add(QueuePreviewPart.Text(block.value))
                }
            }
            is MessageBlock.Reference -> if (block.type == "skill-invocation" || block.type == "file-reference") {
                candidates.add(QueuePreviewPart.Chip(block.label))
            }
            is MessageBlock.Tool, MessageBlock.Citations -> {}
        }
    }
    val parts = ArrayList<QueuePreviewPart>()
    for ((index, part) in candidates.withIndex()) {
        if (part is QueuePreviewPart.Chip) {
            parts.add(part)
            continue
        }
        val text = (part as QueuePreviewPart.Text).value
        val value = if (parts.isEmpty()) text.trimStart() else text
        val breakAt = value.indexOf('\n')
        val line = if (breakAt == -1) value else value.substring(0, breakAt)
        if (line.trim().isNotEmpty()) parts.add(QueuePreviewPart.Text(line.trim()))
        if (breakAt != -1) {
            val truncated = value.substring(breakAt).trim().isNotEmpty() || index < candidates.size - 1
            return QueuePreview(parts, truncated)
        }
    }
    return QueuePreview(parts, false)
}
