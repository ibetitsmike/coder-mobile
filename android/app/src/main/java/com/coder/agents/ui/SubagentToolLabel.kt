package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import org.json.JSONObject

private fun ChildStatus.verb(running: Int, done: Int, failed: Int, timeout: Int) = when {
    this.timeout -> timeout
    this.failed -> failed
    this.running -> running
    else -> done
}

@Composable
internal fun childLabel(child: ChildTool, status: ChildStatus, model: SpawnModel?): String {
    val title = child.title ?: stringResource(when (child.variant) {
        ChildVariant.General -> R.string.subtool_fallback_general
        ChildVariant.Explore -> R.string.subtool_fallback_explore
        ChildVariant.ComputerUse -> R.string.subtool_fallback_computer
    })
    if (child.variant == ChildVariant.ComputerUse && child.action == ChildAction.Wait && !status.running && !status.failed) {
        return stringResource(R.string.subtool_used_computer, title)
    }
    val verb = when (child.action) {
        ChildAction.Spawn -> status.verb(R.string.subtool_spawn_running, R.string.subtool_spawn_done,
            R.string.subtool_spawn_failed, R.string.subtool_spawn_timeout)
        ChildAction.Wait -> status.verb(R.string.subtool_wait_running, R.string.subtool_wait_done,
            R.string.subtool_wait_failed, R.string.subtool_wait_timeout)
        ChildAction.Message -> status.verb(R.string.subtool_message_running, R.string.subtool_message_done,
            R.string.subtool_message_failed, R.string.subtool_message_timeout)
        ChildAction.Interrupt -> status.verb(R.string.subtool_interrupt_running, R.string.subtool_interrupt_done,
            R.string.subtool_interrupt_failed, R.string.subtool_interrupt_timeout)
    }
    val label = stringResource(verb, title)
    if (model == null) return label
    val effort = model.effort(child.reasoningEffort)?.let { stringResource(R.string.subtool_thinking, it) }
    val details = listOfNotNull(model.label.ifEmpty { null }, effort).joinToString(", ")
    return if (details.isEmpty()) label else stringResource(R.string.subtool_with_model, label, details)
}

@Composable
internal fun SubagentTool(child: ChildTool, status: ChildStatus, args: JSONObject?, output: JSONObject?,
    view: ConversationView, feed: ConversationFeed?) {
    val org = view.record?.settings?.organization
    val modelId = child.modelId
    val model = if (feed != null && org != null && modelId != null) {
        LaunchedEffect(feed, org, modelId) { feed.loadSpawnModel(org, modelId) }
        view.spawnModels[org to modelId]
    } else null
    val open = LocalOpenChat.current
    val target = child.target
    val prompt = args.string("prompt")
    val message = args.string("message")
    val report = if (child.chatId.isNotEmpty()) output.string("report") else ""
    val details = prompt.isNotBlank() || message.isNotBlank() || report.isNotBlank()
    val icon = when {
        status.timeout && !status.success -> R.drawable.ic_clock
        status.failed -> R.drawable.ic_error
        child.variant == ChildVariant.ComputerUse -> R.drawable.ic_workspaces
        else -> R.drawable.ic_bot
    }
    ToolCard(childLabel(child, status, model), detail = null, running = status.running && !status.timeout, failed = false,
        initiallyExpanded = false, proseHeader = true,
        leadingIcon = {
            Icon(painterResource(icon), if (status.failed) stringResource(R.string.tool_call_failed) else null,
                Modifier.size(16.dp), tint = if (status.failed) CoderTheme.colors.contentDestructive else CoderTheme.colors.contentSecondary)
        },
        actions = if (open == null || target == null) null else ({
            IconButton(onClick = { open(target) }) {
                Icon(painterResource(R.drawable.ic_external), stringResource(R.string.subtool_view), Modifier.size(18.dp))
            }
        }),
        content = if (!details) null else ({
            Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (prompt.isNotBlank()) ChildText(prompt, stringResource(R.string.subtool_prompt))
                if (message.isNotBlank()) ChildText(message, stringResource(R.string.subtool_response))
                if (report.isNotBlank()) ChildText(report, stringResource(R.string.subtool_report))
            }
        }))
    val recording = output.string("recording_file_id")
    if (!status.running && !status.failed && recording.isNotEmpty()) {
        RecordingPreview(recording, output.string("thumbnail_file_id").ifEmpty { null })
    }
}

@Composable
private fun ChildText(markdown: String, label: String) {
    Box(Modifier.fillMaxWidth().heightIn(max = 256.dp).semantics { contentDescription = label }
        .border(1.dp, CoderTheme.colors.borderDefault, RoundedCornerShape(8.dp))
        .verticalScroll(rememberScrollState()).padding(horizontal = 12.dp, vertical = 8.dp)) {
        MessageMarkdown(markdown, secondary = true)
    }
}
