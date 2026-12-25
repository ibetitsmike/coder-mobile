package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class ShellCommand(
    val command: String,
    val output: String,
    val error: String,
    val exitCode: Int?,
    val backgrounded: Boolean,
    val durationMs: Double?,
    val signal: String?,
    val processRunning: Boolean,
    /** What a `bash` call says it does. It labels the call in place of the command. */
    val description: String = "",
    /** What the server says about a `bash` call. */
    val note: String = "",
) {
    val duration get() = formatShellDurationMs(durationMs)
}

private fun JSONObject?.number(key: String): Double? = when (val value = this?.opt(key)) {
    is Number -> value.toDouble()
    is String -> value.toDoubleOrNull()
    else -> null
}?.takeIf { it.isFinite() }

internal fun processSignals(messages: List<ChatMessage>, results: Map<String, ToolResult>) = buildMap {
    for (message in messages) for (block in message.content.blocks) {
        if (block !is MessageBlock.Tool || (block.workspaceAlias ?: block.name) != "process_signal") continue
        if (results[block.id]?.value.fields()?.opt("success") != true) continue
        val args = block.args.fields()
        val pid = args.string("process_id")
        val signal = args.string("signal")
        if (pid.isNotEmpty() && (signal == "kill" || signal == "terminate")) put(pid, signal)
    }
}

internal fun shellCommand(args: JSONObject?, result: JSONObject?, signals: Map<String, String> = emptyMap(),
    poll: Boolean = false): ShellCommand {
    val command = if (poll) result.string("command").trim() else args.string("command")
    val trimmed = command.trimEnd()
    val trailing = trimmed.endsWith('&') && !trimmed.endsWith("&&") && !trimmed.endsWith("|&")
    val backgroundId = result.string("background_process_id")
    val backgrounded = !poll && (result?.opt("backgrounded") == true ||
        result?.has("backgrounded") != true && backgroundId.isNotBlank() && (args?.opt("run_in_background") == true || trailing))
    val duration = if (poll || backgrounded) null else result.number("wall_duration_ms") ?: result.number("duration_ms")
    val process = backgroundId.ifEmpty { result.string("process_id") }.ifEmpty { args.string("process_id") }
    val signal = if (!poll && result?.opt("canceled") == true) "kill" else signals[process]
    return ShellCommand(command, result.string("output").trim(), result.string("error").trim().ifEmpty { result.string("message").trim() },
        result.number("exit_code")?.toInt(), backgrounded, duration, signal, poll && result?.opt("running") == true && signal != "kill")
}

/**
 * Whether the call runs a command: `execute`, or the server's `bash` (DECISIONS O17). A client tool
 * can be named bash too, with other arguments. The description streams after the command.
 */
internal fun MessageBlock.Tool.isShellCall(running: Boolean): Boolean = when (name) {
    "execute" -> true
    "bash" -> args.fields().let { it?.opt("command") is String && (running || it.opt("description") is String) }
    else -> false
}

/** The command of a shell call, or the one a `process_output` call polls. */
internal fun MessageBlock.Tool.shell(result: ToolResult?, running: Boolean, signals: Map<String, String>): ShellCommand? {
    val poll = name == "process_output"
    if (!poll && !isShellCall(running)) return null
    // An image that a server tool returned holds the result of the command as text.
    val value = if (name == "bash" && result?.media != null) Payload(result.media.text, false) else result?.value
    val input = args.fields()
    val fields = value.fields()
    val shell = shellCommand(input, fields, signals, poll)
    if (name != "bash") return if (fields == null) shell.copy(output = value?.raw.orEmpty()) else shell
    // A command that ran one server tool has the result of that tool, which has no exit code.
    val command = fields?.opt("exit_code") is Number
    // Its message is only an error when the call failed. The web always shows it as one.
    val error = if (command || result?.failed == true || fields.string("error").isNotBlank()) shell.error else ""
    val output = if (command || result?.streaming != false || shell.output.isNotEmpty() || error.isNotEmpty()) shell.output
        else value.formatted()
    return shell.copy(output = output, error = error, description = input.string("description").trim(),
        note = if (command) fields.string("note").trim() else "")
}

// formatResultOutput (tools/utils.ts).
private fun Payload?.formatted(): String {
    val text = this?.raw?.trim().orEmpty()
    return try {
        when (text.firstOrNull()) {
            '{' -> JSONObject(text).let { it.string("content").trim().ifEmpty { it.toString(2).plainSlashes() } }
            '[' -> JSONArray(text).toString(2).plainSlashes()
            else -> text
        }
    } catch (_: JSONException) {
        text
    }
}

// Android's JSON writer escapes every slash.
private fun String.plainSlashes() = replace("\\/", "/")
