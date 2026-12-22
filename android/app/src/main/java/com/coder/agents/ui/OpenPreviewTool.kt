package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelPreviews
import com.coder.agents.conversation.parseOpenPreviewResult
import com.coder.agents.conversation.string
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

@Composable
internal fun OpenPreviewTool(mcpServer: String?, args: JSONObject?, output: JSONObject?, running: Boolean, failed: Boolean,
    view: ConversationView, previews: PanelPreviews?) {
    val preview = remember(output, running, failed) { if (running || failed) null else parseOpenPreviewResult(output) }
    val title = preview?.title ?: args.string("title").trim().ifEmpty { stringResource(R.string.preview_default_title) }
    val label = when {
        running -> stringResource(R.string.preview_preparing, title)
        failed -> stringResource(R.string.preview_open_failed, title)
        else -> title
    }
    val detail = if (failed) output.string("error").ifBlank { stringResource(R.string.preview_error_fallback) } else null
    val action: (@Composable () -> Unit)? = if (preview == null || previews?.available(view) != true) null else ({
        // An MCP server could copy the tool's name.
        val blocked = if (mcpServer != null) R.string.preview_mcp_only else previews.blocked(preview, view)
        if (blocked != null) Text(stringResource(blocked), Modifier.widthIn(max = 180.dp).padding(vertical = 8.dp),
            style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.End)
        else Surface(onClick = { previews.open(preview) }, shape = CircleShape, color = CoderTheme.colors.surfaceRaised,
            border = BorderStroke(1.dp, CoderTheme.colors.borderSecondary)) {
            Text(stringResource(R.string.preview_open), Modifier.heightIn(min = 36.dp).padding(horizontal = 14.dp, vertical = 8.dp),
                style = CoderTheme.type.bodySmall)
        }
    })
    ToolCard(label, detail, running, failed, initiallyExpanded = failed, proseHeader = true,
        leadingIcon = { ToolIcon("open_preview", running) }, actions = action)
}
