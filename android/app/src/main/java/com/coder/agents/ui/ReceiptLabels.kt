package com.coder.agents.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.conversation.*
import kotlin.math.roundToLong

@Composable
internal fun ReceiptLine.label(transcript: Transcript, tools: Transcript.Tools, live: MessageContent): String {
    thinking?.let { title ->
        return title.heading?.let { stringResource(R.string.thinking_about, it) } ?: title.preview ?: stringResource(R.string.thinking)
    }
    val source = call ?: return ""
    val tool = source.tool
    val name = tool.name
    if (agents > 1) return stringResource(R.string.receipt_spawned, agents)
    if (actions > 0) return stringResource(R.string.receipt_computer)
    shell?.let { return shellLabel(tool, it, running, source.result?.failed == true) }
    if (paths.isNotEmpty()) {
        val file = if (paths.size == 1) paths.first().substringAfterLast('/') else stringResource(R.string.receipt_files, paths.size)
        return receiptFileLabel(name, file, running, failed)
    }
    val args = remember(tool.args) { tool.args.fields() }
    val output = remember(source.result) { source.result?.value.fields() }
    childAction(name)?.let { action ->
        val child = tools.children.describe(action, name, args, output)
        return childLabel(child, childStatus(source.result, output, running, null), model = null)
    }
    AcpAction.from(name)?.let { return acpLabel(it, transcript.acpSessions.resolve(args, output, live), running) }
    if (name == "web_search" && tool.providerExecuted) return webSearchLabel(args, running, failed, source.result != null).text
    return toolLabel(tool, args, output, running, failed, receipt = true)
}

@Composable
internal fun receiptFileLabel(name: String, file: String, running: Boolean, failed: Boolean): String {
    val verb = when (name) {
        "read_file" -> if (running) R.string.tool_reading else R.string.tool_read
        "write_file" -> when {
            running -> R.string.receipt_writing
            failed -> R.string.receipt_write_failed
            else -> R.string.receipt_wrote
        }
        else -> when {
            running -> R.string.receipt_editing
            failed -> R.string.receipt_edit_failed
            else -> R.string.receipt_edited
        }
    }
    return stringResource(verb, file)
}

internal fun ReceiptLine.icon(): Int {
    val name = call?.tool?.name ?: return R.drawable.ic_receipt_lightbulb
    return when (name) {
        "execute", "process_list", "process_signal" -> R.drawable.ic_tool_terminal
        "process_output" -> R.drawable.ic_receipt_activity
        "edit_files", "write_file" -> R.drawable.ic_queue_edit
        "read_file", "read_skill", "read_skill_file" -> R.drawable.ic_receipt_file_text
        "web_search" -> R.drawable.ic_receipt_globe
        "computer" -> R.drawable.ic_receipt_monitor
        "attach_file" -> R.drawable.ic_receipt_paperclip
        "advisor" -> R.drawable.ic_receipt_compass
        "find_tools" -> R.drawable.ic_search
        "read_template", "list_templates", "create_workspace", "start_workspace", "stop_workspace" -> R.drawable.ic_workspaces
        "list_agents", "list_subagent_models" -> R.drawable.ic_bot
        else -> if (childAction(name) != null || AcpAction.from(name) != null) R.drawable.ic_bot else R.drawable.ic_receipt_wrench
    }
}

@Composable
internal fun Receipt.tallyLabels(): List<String> {
    val labels = mutableListOf<String>()
    for (group in ReceiptGroup.entries) {
        val count = tally[group] ?: continue
        val id = when (group) {
            ReceiptGroup.Command -> R.plurals.receipt_commands
            ReceiptGroup.Edit -> R.plurals.receipt_edits
            ReceiptGroup.Read -> R.plurals.receipt_reads
            ReceiptGroup.Search -> R.plurals.receipt_searches
            ReceiptGroup.Agent -> R.plurals.receipt_agents
            ReceiptGroup.Other -> null
        }
        labels += if (id == null) stringResource(R.string.receipt_other, count) else pluralStringResource(id, count, count)
    }
    if (failures > 0) labels += stringResource(R.string.receipt_failures, failures)
    return labels
}

@Composable
internal fun ReceiptLine.countLabel(): String? = when {
    pages > 0 -> pluralStringResource(R.plurals.receipt_pages, pages, pages)
    actions > 0 -> pluralStringResource(R.plurals.receipt_actions, actions, actions)
    else -> null
}

@Composable
internal fun ReceiptLine.signalLabel(): String? = when (signal) {
    "kill" -> stringResource(R.string.receipt_killed)
    "terminate" -> stringResource(R.string.receipt_terminated)
    else -> null
}

@Composable
private fun spokenDuration(ms: Long?, live: Boolean = false): String? {
    if (ms == null || ms < 1000) return null
    val seconds = (ms / 1000.0).roundToLong()
    val hours = seconds / 3600
    val minutes = seconds / 60 % 60
    val rest = seconds % 60
    return listOfNotNull(
        if (hours > 0) pluralStringResource(R.plurals.receipt_hours, hours.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(), hours) else null,
        if (minutes > 0) pluralStringResource(R.plurals.receipt_minutes, minutes.toInt(), minutes) else null,
        if (hours == 0L && rest > 0 && (!live || minutes == 0L)) pluralStringResource(R.plurals.receipt_seconds, rest.toInt(), rest) else null,
    ).joinToString(" ")
}

@Composable
internal fun ReceiptLine.description(label: String): String = listOfNotNull(
    label.removeSuffix("…"),
    if (added > 0) pluralStringResource(R.plurals.receipt_added, added, added) else null,
    if (removed > 0) pluralStringResource(R.plurals.receipt_removed, removed, removed) else null,
    exitCode?.let { stringResource(R.string.receipt_exit, it) } ?: if (failed) stringResource(R.string.receipt_failed) else null,
    signalLabel(), if (policy) stringResource(R.string.tool_policy) else null, countLabel(), spokenDuration(durationMs),
).joinToString(", ")

internal data class ReceiptHeader(val title: String, val steps: String?, val spoken: String)

@Composable
internal fun TranscriptRow.receiptHeader(now: Long): ReceiptHeader {
    val duration = if (working) work.start?.let { now - it } else work.duration
    val count = modelSteps
    val steps = if (count == 0) null else pluralStringResource(
        if (partial) R.plurals.steps_count_partial else R.plurals.steps_count, count, count)
    val short = receiptDuration(duration)
    if (short == null) {
        val title = when {
            working -> stringResource(R.string.working)
            steps == null -> stringResource(R.string.steps_completed)
            else -> stringResource(R.string.steps_completed_count, steps)
        }
        return ReceiptHeader(title, null, title)
    }
    val verb = when {
        working -> if (partial) R.string.steps_working_partial else R.string.steps_working
        partial -> R.string.steps_worked_partial
        else -> R.string.steps_worked
    }
    val spoken = stringResource(verb, spokenDuration(duration, working).orEmpty())
    return ReceiptHeader(stringResource(verb, short), steps, listOfNotNull(spoken, steps).joinToString(", "))
}
