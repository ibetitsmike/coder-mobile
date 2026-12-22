package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.optional
import com.coder.agents.conversation.AppPreviewTarget
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.PreviewAction
import com.coder.agents.conversation.parseOpenPreviewResult
import com.coder.agents.conversation.previewUnavailableReason
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

// The open_preview tool card (OpenPreviewTool.tsx): the title while it
// opens, an "Open preview" button that shows the preview in the panel, or
// why this reader cannot open it.
@Composable
internal fun OpenPreviewTool(tool: MessageBlock.Tool, args: JSONObject?, output: JSONObject?, running: Boolean,
    failed: Boolean, view: ConversationView, feed: ConversationFeed?) {
    val preview = if (failed) null else parseOpenPreviewResult(output, tool.id)
    val title = preview?.title ?: args?.optional("title")?.trim()?.takeIf { it.isNotEmpty() }
        ?: stringResource(R.string.preview_default_title)
    val label = when {
        running -> stringResource(R.string.preview_preparing, title)
        failed -> stringResource(R.string.preview_open_failed, title)
        else -> title
    }
    val access = feed?.previews?.access(view)
    val action = when {
        preview == null || access == null -> null
        else -> {
            val reason = previewUnavailableReason(preview, access.workspaceId, access.agentName, tool.mcpServerConfigId)
            when {
                reason != null -> PreviewAction.Unavailable(reason)
                access.unavailableReason != null -> PreviewAction.Unavailable(access.unavailableReason)
                else -> PreviewAction.Open(preview)
            }
        }
    }
    val detail = if (failed) {
        output?.optional("error")?.takeIf { it.isNotBlank() } ?: stringResource(R.string.preview_error_fallback)
    } else null
    OpenPreviewCard(label, detail, running, failed, action) { target -> feed?.previews?.open(target) }
}

@Composable
private fun OpenPreviewCard(label: String, detail: String?, running: Boolean, failed: Boolean,
    action: PreviewAction?, onOpen: (AppPreviewTarget) -> Unit) {
    ToolCard(label, detail, running, failed, initiallyExpanded = failed,
        leadingIcon = { ToolIcon("open_preview", running) },
        actions = when (action) {
            null -> null
            is PreviewAction.Open -> ({ OpenPreviewButton(action.target, onOpen) })
            is PreviewAction.Unavailable -> ({
                Text(stringResource(action.reason), style = CoderTheme.type.caption,
                    color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Right, maxLines = 2,
                    modifier = Modifier.widthIn(max = 180.dp))
            })
        })
}

// The tab capsule's shape, so opening reads like the panel's own tabs.
@Composable
private fun OpenPreviewButton(target: AppPreviewTarget, onOpen: (AppPreviewTarget) -> Unit) {
    val colors = CoderTheme.colors
    Surface(onClick = { onOpen(target) }, shape = CircleShape, color = colors.surfaceRaised,
        contentColor = colors.contentSecondary, border = BorderStroke(1.dp, colors.borderSecondary),
        modifier = Modifier.heightIn(min = 36.dp).minimumInteractiveComponentSize()) {
        Text(stringResource(R.string.preview_open), style = CoderTheme.type.code,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp))
    }
}
