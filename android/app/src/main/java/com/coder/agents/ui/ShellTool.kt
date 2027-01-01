package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.DisplayPreferences
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.ShellCommand
import com.coder.agents.conversation.ToolMedia
import com.coder.agents.conversation.receiptDuration
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun ShellTool(tool: MessageBlock.Tool, shell: ShellCommand, media: ToolMedia?, running: Boolean,
    failed: Boolean, mode: String, origin: ToolOrigin?, calls: (@Composable () -> Unit)? = null) {
    val recessed = LocalInsideReceipt.current
    val poll = tool.name == "process_output"
    if (!poll && shell.command.isBlank()) return
    val output = shell.output
    val hasDetails = output.isNotBlank() || shell.error.isNotEmpty() || media != null || shell.note.isNotEmpty()
    val colors = CoderTheme.colors
    val start = if (running && !poll && !shell.backgrounded) {
        tool.startedAt?.toEpochMilli() ?: if (recessed) null else rememberSaveable { System.currentTimeMillis() }
    } else null
    if (!recessed && !poll && running && !hasDetails && !shell.backgrounded) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CoderSpinner()
            // One band sweeps across both.
            Row(Modifier.weight(1f).wrapContentWidth(Alignment.Start).shimmer(true), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(shell.description.ifEmpty { stringResource(R.string.conversation_running) }, style = CoderTheme.type.bodySmall,
                    color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(shell.command, style = CoderTheme.type.code, color = colors.contentSecondary, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
            }
            if (start != null) CommandElapsed(start)
            CopyButton(shell.command, stringResource(R.string.tool_copy_command))
        }
        return
    }
    val checking = running || shell.processRunning
    val label = shellLabel(tool, shell, running && (recessed || poll), !running && failed)
    val signal = shell.signal?.takeUnless { checking }
    val preview = hasDetails || !recessed && !poll && (running || shell.backgrounded || signal != null)
    val auto = mode == DisplayPreferences.Auto
    val body: (@Composable () -> Unit)? = if (poll && !hasDetails) null else {
        {
            if (start != null && !recessed) CommandElapsed(start, Modifier.padding(start = 12.dp, top = 8.dp))
            ToolDetail(buildAnnotatedString {
                withStyle(SpanStyle(color = colors.contentPrimary)) { append(shell.command) }
                if (output.isNotEmpty()) {
                    if (length > 0) append('\n')
                    withStyle(SpanStyle(color = if (failed) colors.contentDestructive else colors.contentSecondary)) { append(output) }
                }
                if (shell.error.isNotEmpty()) {
                    if (length > 0) append('\n')
                    withStyle(SpanStyle(color = colors.contentDestructive)) { append(shell.error) }
                }
            })
            // The text of the image is the command's result, which is above.
            if (media != null) ToolMediaContent(media.copy(text = ""), stringResource(R.string.tool_media_image))
            if (shell.note.isNotEmpty()) Text(shell.note, Modifier.padding(start = 12.dp, end = 12.dp, bottom = 10.dp),
                style = CoderTheme.type.caption, color = colors.contentSecondary)
            calls?.invoke()
        }
    }
    key(mode, auto && preview) {
        val exit = if (recessed) shell.exitCode?.takeIf { signal == null && it > 0 } else shell.exitCode
        ToolCard(label, null, running, failed || recessed && signal == null && shell.error.isNotBlank(), exitCode = exit,
            initiallyExpanded = mode == DisplayPreferences.Expanded || auto && preview,
            origin = origin,
            leadingIcon = {
                val description = when (signal) {
                    "kill" -> stringResource(R.string.tool_signal_killed)
                    "terminate" -> stringResource(R.string.tool_signal_terminated)
                    else -> null
                }
                if (signal == null) ToolIcon(tool.name, recessed && checking, origin?.server)
                else Icon(painterResource(R.drawable.ic_signal), description, Modifier.size(16.dp),
                    tint = if (recessed && checking) colors.contentLink else colors.contentSecondary)
            },
            secondaryLabel = if (recessed) receiptDuration(shell.durationMs?.toLong())
                else shell.duration.takeIf { it.isNotEmpty() }?.let { stringResource(R.string.tool_command_duration, it) },
            actions = if (recessed && start != null) ({ CommandElapsed(start) }) else null,
            copy = when {
                !poll -> shell.command to stringResource(R.string.tool_copy_command)
                output.isNotBlank() -> output to stringResource(R.string.tool_copy_output)
                else -> null
            }, content = body)
    }
}

@Composable
internal fun shellLabel(tool: MessageBlock.Tool, shell: ShellCommand, running: Boolean, failed: Boolean): String {
    val poll = tool.name == "process_output"
    val checking = running || shell.processRunning
    if (shell.description.isNotEmpty()) {
        return if (shell.backgrounded) stringResource(R.string.tool_bash_background, shell.description) else shell.description
    }
    return when {
        poll && shell.command.isEmpty() -> stringResource(R.string.tool_process_output)
        poll -> stringResource(when {
            checking -> R.string.tool_process_checking
            shell.exitCode != null && shell.exitCode != 0 -> R.string.tool_process_failed
            else -> R.string.tool_process_checked
        }, shell.command)
        else -> stringResource(when {
            running -> R.string.receipt_running
            failed -> R.string.tool_command_failed
            shell.backgrounded -> R.string.tool_command_background
            else -> R.string.tool_command_ran
        }, tool.commandSummary.ifEmpty { shell.command })
    }
}
