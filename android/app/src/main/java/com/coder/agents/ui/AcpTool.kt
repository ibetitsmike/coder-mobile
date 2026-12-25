package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

@Composable
internal fun acpLabel(action: AcpAction, session: AcpSession, running: Boolean): String {
    val verb = when (action) {
        AcpAction.Spawn -> if (running) R.string.subtool_acp_spawn_running else R.string.subtool_acp_spawn_done
        AcpAction.Message -> if (running) R.string.subtool_acp_message_running else R.string.subtool_acp_message_done
        AcpAction.Wait -> if (running) R.string.subtool_acp_wait_running else R.string.subtool_acp_wait_done
        AcpAction.Interrupt -> if (running) R.string.subtool_acp_interrupt_running else R.string.subtool_acp_interrupt_done
    }
    val fallback = stringResource(R.string.subtool_acp_agent)
    return stringResource(verb, session.agent.ifEmpty { fallback }, session.prompt.ifEmpty { fallback })
}

@Composable
internal fun AcpTool(action: AcpAction, session: AcpSession, args: JSONObject?, output: JSONObject?,
    result: ToolResult?, running: Boolean, thinking: String, nested: @Composable (MessageBlock.Tool, ToolResult) -> Unit) {
    val error = remember(result, output) { acpFailure(result, output).orEmpty() }
    val prompt = args.string("prompt").ifEmpty { args.string("message") }
    val wait = action == AcpAction.Wait
    val hasContent = wait || prompt.isNotEmpty() || error.isNotEmpty()
    val failed = result?.failed == true
    val icon = remember(args, output, session) { acpHarnessIcon(acpHarness(args, output), session.agent) }
    ToolCard(acpLabel(action, session, running), detail = null, running = running, failed = failed || error.isNotEmpty(),
        initiallyExpanded = true, leadingIcon = {
            Box(Modifier.size(16.dp)) { SuppliedIcon(icon, 16.dp, emojiShare = 1f) { ToolIcon("spawn_agent", running) } }
        }, content = if (!hasContent) null else ({
            Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (wait) {
                    val stream = result?.acp
                    val activity = remember(stream, output) { stream?.activity() ?: acpActivity(output?.optJSONArray("messages")) }
                    AcpLog(activity, output, running, !running && !failed, thinking, nested)
                } else if (prompt.isNotEmpty()) MessageMarkdown(prompt)
                if (error.isNotEmpty()) Text(error, Modifier.semantics { liveRegion = LiveRegionMode.Assertive },
                    color = CoderTheme.colors.contentDestructive, style = CoderTheme.type.bodySmall)
            }
        }))
}

@Composable
private fun AcpLog(activity: MessageContent, output: JSONObject?, running: Boolean, completed: Boolean,
    thinking: String, nested: @Composable (MessageBlock.Tool, ToolResult) -> Unit) {
    val label = stringResource(R.string.acp_activity)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 384.dp).semantics { contentDescription = label },
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (activity.blocks.isEmpty()) item {
            val preview = output.string("output").ifEmpty { output.string("response") }
            if (preview.isNotEmpty()) MessageMarkdown(preview, streaming = running)
            else Text(stringResource(if (running) R.string.acp_waiting else R.string.acp_empty),
                style = type.bodySmall, color = colors.contentSecondary)
        }
        itemsIndexed(activity.blocks) { index, block ->
            when (block) {
                is MessageBlock.Tool -> key(block.id) { nested(block, activity.results.getValue(block.id)) }
                is MessageBlock.Text -> if (block.reasoning) key(index) {
                    ThinkingBlock(block.value, thinking, streaming = running && index == activity.blocks.lastIndex)
                } else MessageMarkdown(block.value, streaming = running)
                is MessageBlock.Reference, MessageBlock.Citations -> Unit
            }
        }
        if (output?.opt("timed_out") == true) item {
            Text(stringResource(R.string.acp_timeout), style = type.bodySmall, color = colors.contentSecondary)
        }
        if (completed) item {
            Text(stringResource(R.string.acp_completed), style = type.caption, color = colors.contentSecondary)
        }
    }
}
