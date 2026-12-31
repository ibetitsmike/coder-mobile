package com.coder.agents.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.conversation.McpServer
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.ToolResult
import com.coder.agents.conversation.running
import com.coder.agents.files.fileNameText

/** What an opened card says about a call when its row does not name the tool or the server. */
internal data class ToolOrigin(val tool: String?, val server: McpServer? = null, val unlisted: Boolean = false)

internal fun toolOrigin(tool: MessageBlock.Tool, result: ToolResult?, showsIntent: Boolean, servers: List<McpServer>): ToolOrigin? {
    if (!showsIntent && tool.workspaceAlias == null) return null
    val name = if (showsIntent) humanize(tool.name.substringAfterLast("__")) else null
    val server = servers.running(tool, result)
    // An empty list has not been loaded yet.
    val unlisted = server == null && servers.isNotEmpty() &&
        !(tool.mcpServerConfigId ?: result?.mcpServerConfigId).isNullOrBlank()
    return if (name == null && server == null && !unlisted) null else ToolOrigin(name, server, unlisted)
}

@Composable
internal fun ToolOrigin.text(): String {
    val server = server?.let { fileNameText(it.name) }
    return when {
        tool != null && server != null -> stringResource(R.string.tool_origin_server, tool, server)
        tool != null && unlisted -> stringResource(R.string.tool_origin_unlisted, tool)
        tool != null -> tool
        server != null -> stringResource(R.string.tool_through_server, server)
        else -> stringResource(R.string.tool_through_unlisted)
    }
}
