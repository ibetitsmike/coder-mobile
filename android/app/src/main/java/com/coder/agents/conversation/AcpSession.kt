package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal enum class AcpAction(val tool: String) {
    Spawn("acp_spawn_agent"), Wait("acp_wait_agent"), Message("acp_message_agent"), Interrupt("acp_interrupt_agent");

    companion object {
        fun from(name: String) = entries.firstOrNull { it.tool == name }
    }
}

internal data class AcpSession(val agent: String, val prompt: String)

private data class SessionKey(val harness: String, val directory: String, val id: String)

internal fun acpHarness(input: JSONObject?, output: JSONObject?) = output.string("harness_id")
    .ifEmpty { input.string("harness_id") }.ifEmpty { input?.optJSONObject("agent").string("harness_id") }

private fun sessionKey(input: JSONObject?, output: JSONObject?): SessionKey? {
    val harness = acpHarness(input, output)
    val directory = output.string("working_directory").ifEmpty { input.string("working_directory") }
    val id = output.string("session_id").ifEmpty { input.string("session_id") }
    if (harness.isEmpty() || directory.isEmpty() || id.isEmpty()) return null
    return SessionKey(harness, directory, id)
}

internal class AcpSessions(messages: List<ChatMessage>, results: Map<String, ToolResult>) {
    private val stored = mutableMapOf<SessionKey, AcpSession>()
    private val pending = mutableListOf<MessageBlock.Tool>()

    init {
        for (message in messages) for (tool in message.content.blocks) {
            if (tool !is MessageBlock.Tool || AcpAction.from(tool.name) == null) continue
            val result = results[tool.id]
            if (result == null) pending.add(tool)
            val input = tool.args.fields()
            val output = result?.value.fields()
            val key = sessionKey(input, output) ?: continue
            stored[key] = descriptor(tool, input, output, stored[key])
        }
    }

    private fun descriptor(tool: MessageBlock.Tool, input: JSONObject?, output: JSONObject?, previous: AcpSession?): AcpSession {
        val prompt = if (tool.name == AcpAction.Spawn.tool) input.string("prompt") else ""
        return AcpSession(output.string("harness_display_name").ifEmpty { previous?.agent.orEmpty() },
            prompt.ifEmpty { previous?.prompt.orEmpty() })
    }

    fun resolve(input: JSONObject?, output: JSONObject?, live: MessageContent): AcpSession {
        val key = sessionKey(input, output)
        var saved = stored[key]
        if (key != null) {
            fun update(tool: MessageBlock.Tool) {
                val args = tool.args.fields()
                val result = live.results[tool.id]?.value.fields()
                if (sessionKey(args, result) == key) saved = descriptor(tool, args, result, saved)
            }
            for (tool in pending) if (tool.id in live.results) update(tool)
            for (tool in live.blocks) if (tool is MessageBlock.Tool && AcpAction.from(tool.name) != null) update(tool)
        }
        return AcpSession(
            output.string("harness_display_name").ifEmpty { saved?.agent.orEmpty() }.ifEmpty { acpHarness(input, output) },
            saved?.prompt.orEmpty().ifEmpty { input.string("prompt") },
        )
    }
}

// A failed call can have no displayable message. Only null allows the generic success fallback.
internal fun acpFailure(result: ToolResult?, output: JSONObject?): String? {
    val raw = output?.toolError() ?: result?.takeIf { it.failed }?.value?.raw
        ?: return if (result?.failed == true) "" else null
    val error = parseRecord(raw) ?: return raw as? String ?: ""
    if (error.has("detail") && error.opt("detail") !is String ||
        error.has("validations") && error.opt("validations") !is JSONArray) return ""
    return error.string("message")
}
