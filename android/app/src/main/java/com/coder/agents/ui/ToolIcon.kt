package com.coder.agents.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.AcpAction
import com.coder.agents.conversation.McpServer
import com.coder.agents.conversation.childAction
import com.coder.agents.ui.theme.CoderTheme

internal fun toolIcon(name: String): Int = when (name) {
    "execute", "bash", "process_list", "process_signal" -> R.drawable.ic_tool_terminal
    "process_output" -> R.drawable.ic_receipt_activity
    "edit_files", "write_file" -> R.drawable.ic_queue_edit
    "read_file", "read_skill", "read_skill_file" -> R.drawable.ic_receipt_file_text
    "web_search" -> R.drawable.ic_receipt_globe
    "open_preview" -> R.drawable.ic_receipt_network
    "computer" -> R.drawable.ic_receipt_monitor
    "attach_file" -> R.drawable.ic_receipt_paperclip
    "advisor" -> R.drawable.ic_receipt_compass
    "ask_user_question" -> R.drawable.ic_tool_question
    "find_tools" -> R.drawable.ic_search
    "read_template", "list_templates", "create_workspace", "request_workspace" -> R.drawable.ic_tool_server
    "start_workspace" -> R.drawable.ic_tool_power
    "stop_workspace" -> R.drawable.ic_tool_power_off
    "chat_summarized" -> R.drawable.ic_tool_summarize
    "chat_cleared" -> R.drawable.ic_tool_clear
    "list_agents", "list_subagent_models" -> R.drawable.ic_bot
    else -> if (childAction(name) != null || AcpAction.from(name) != null) R.drawable.ic_bot else R.drawable.ic_receipt_wrench
}

@Composable
internal fun ToolIcon(name: String, running: Boolean = false, server: McpServer? = null) {
    val colors = CoderTheme.colors
    @Composable
    fun Symbol() = Icon(painterResource(toolIcon(name)), null, Modifier.size(16.dp),
        tint = if (running) colors.contentLink else colors.contentSecondary)
    if (server == null) return Symbol()
    // The web flattens the logo to one color, which makes a logo with a background a blank square (DECISIONS P44).
    Box(Modifier.size(16.dp).clip(RoundedCornerShape(3.dp)).semantics { contentDescription = server.name },
        contentAlignment = Alignment.Center) {
        SuppliedIcon(server.iconUrl, 16.dp, emojiShare = 0.8f) { Symbol() }
    }
}
