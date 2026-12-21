package com.coder.agents.conversation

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
