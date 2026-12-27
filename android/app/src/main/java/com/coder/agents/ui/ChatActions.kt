package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale

@Composable
internal fun ChatAction.label(childCount: Int): String = when (this) {
    ChatAction.Pin -> stringResource(R.string.action_pin)
    ChatAction.Unpin -> stringResource(R.string.action_unpin)
    ChatAction.MoveUp -> stringResource(R.string.action_move_up)
    ChatAction.MoveDown -> stringResource(R.string.action_move_down)
    ChatAction.MarkRead -> stringResource(R.string.action_mark_read)
    ChatAction.MarkUnread -> stringResource(R.string.action_mark_unread)
    ChatAction.Rename -> stringResource(R.string.action_rename)
    ChatAction.Move -> stringResource(R.string.action_move)
    ChatAction.Share -> stringResource(R.string.action_share)
    ChatAction.ShowSubagents -> stringResource(R.string.chat_show_subagents, childCount)
    ChatAction.HideSubagents -> stringResource(R.string.chat_hide_subagents)
    ChatAction.OpenWindow -> stringResource(R.string.window_open)
    ChatAction.ViewPullRequest -> stringResource(R.string.action_view_pull_request)
    ChatAction.CopyId -> stringResource(R.string.action_copy_id)
    ChatAction.CopyBranch -> stringResource(R.string.action_copy_branch)
    ChatAction.Archive -> stringResource(R.string.action_archive)
    ChatAction.ArchiveAndDelete -> stringResource(R.string.action_archive_delete)
    ChatAction.Unarchive -> stringResource(R.string.action_unarchive)
}

internal val ChatAction.icon: Int
    get() = when (this) {
        ChatAction.Pin -> R.drawable.ic_action_pin
        ChatAction.Unpin -> R.drawable.ic_action_unpin
        ChatAction.MoveUp -> R.drawable.ic_up
        ChatAction.MoveDown -> R.drawable.ic_down
        ChatAction.MarkRead -> R.drawable.ic_action_mark_read
        ChatAction.MarkUnread -> R.drawable.ic_action_mark_unread
        ChatAction.Rename -> R.drawable.ic_queue_edit
        ChatAction.Move -> R.drawable.ic_action_move
        ChatAction.Share -> R.drawable.ic_action_share
        ChatAction.ShowSubagents, ChatAction.HideSubagents -> R.drawable.ic_bot
        ChatAction.OpenWindow -> R.drawable.ic_window
        ChatAction.ViewPullRequest -> R.drawable.ic_pull_request
        ChatAction.CopyId -> R.drawable.ic_action_copy_id
        ChatAction.CopyBranch -> R.drawable.ic_action_copy_branch
        ChatAction.Archive -> R.drawable.ic_action_archive
        ChatAction.ArchiveAndDelete -> R.drawable.ic_trash
        ChatAction.Unarchive -> R.drawable.ic_action_unarchive
    }

@Composable
internal fun ChatActions(
    chat: ChatSummary,
    subtitle: String,
    project: String?,
    pullRequest: String?,
    actions: List<ChatAction>,
    onAction: (ChatAction) -> Unit,
    onDismiss: () -> Unit,
    onStop: (() -> Unit)? = null,
    online: Boolean = true,
) {
    val colors = CoderTheme.colors
    val sheetTitle = stringResource(R.string.action_sheet_title)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = sheetTitle }) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            ChatActionsHeader(chat, subtitle)
            HorizontalDivider(color = colors.borderDefault)
            if (!online) Text(stringResource(R.string.offline_action), Modifier.padding(horizontal = 24.dp, vertical = 8.dp),
                style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            if (onStop != null) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onStop)
                    .padding(horizontal = 24.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(painterResource(R.drawable.ic_stop), null, Modifier.size(20.dp))
                    Text(stringResource(R.string.composer_stop), style = CoderTheme.type.listTitle)
                }
            }
            val archiveIndex = actions.indexOfFirst { it == ChatAction.Archive || it == ChatAction.Unarchive }
            actions.forEachIndexed { index, action ->
                if (index == archiveIndex && index > 0) {
                    HorizontalDivider(Modifier.padding(vertical = 8.dp), color = colors.borderDefault)
                }
                val trailing = when (action) {
                    ChatAction.Move -> project
                    ChatAction.ViewPullRequest -> pullRequest
                    else -> null
                }
                ChatActionRow(
                    action = action,
                    label = action.label(chat.children.size),
                    trailing = trailing,
                    enabled = chat.enabled(action, online),
                    onAction = onAction,
                )
            }
            if (online && ChatAction.Archive in actions) ArchiveHint(chat)
        }
    }
}

@Composable
private fun ChatActionsHeader(chat: ChatSummary, subtitle: String) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val large = LocalDensity.current.fontScale > largeTextScale
    val changes = chat.additions > 0 || chat.deletions > 0
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 24.dp, top = 4.dp, end = 24.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(24.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            ChatStatusSlot(chat.status)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                chat.title,
                style = type.listTitle,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.semantics { heading() },
            )
            Text(
                subtitle,
                style = type.listSupporting,
                color = colors.contentSecondary,
                maxLines = if (large) 2 else 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (large && changes) LineCounts(chat.additions, chat.deletions)
        }
        if (!large && changes) {
            LineCounts(chat.additions, chat.deletions)
        }
    }
}

@Composable
private fun ArchiveHint(chat: ChatSummary) {
    val hint = when (chat.block) {
        FamilyBlock.Active -> R.string.action_active
        FamilyBlock.Paused -> R.string.action_paused
        null -> return
    }
    Text(stringResource(hint), Modifier.padding(horizontal = 24.dp),
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}

@Composable
private fun ChatActionRow(
    action: ChatAction,
    label: String,
    trailing: String?,
    enabled: Boolean,
    onAction: (ChatAction) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val large = LocalDensity.current.fontScale > largeTextScale
    val destructive = enabled && action == ChatAction.ArchiveAndDelete
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .semantics(mergeDescendants = true) {}
            .clickable(enabled = enabled, role = Role.Button, onClickLabel = label) { onAction(action) }
            .padding(horizontal = 24.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            painterResource(action.icon),
            null,
            Modifier.size(24.dp),
            tint = if (destructive) colors.contentDestructive else colors.contentSecondary,
        )
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Text(label, style = type.listTitle, color = when {
                destructive -> colors.contentDestructive
                enabled -> colors.contentPrimary
                else -> colors.contentSecondary
            })
            if (large && trailing != null) Text(trailing, style = type.bodySmall, color = colors.contentSecondary)
        }
        if (!large && trailing != null) {
            Text(
                trailing,
                modifier = Modifier.widthIn(max = 128.dp),
                style = type.bodySmall,
                color = colors.contentSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
