package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal fun acpActivity(messages: JSONArray?): MessageContent = activity(transcriptParts(messages))

private sealed interface Part {
    class Text(val block: MessageBlock.Text) : Part
    class Call(val block: MessageBlock.Tool) : Part
    class Result(val id: String, val value: ToolResult) : Part
}

private val waiting = ToolResult(null, failed = false, streaming = true, reasoning = "")

private fun activity(parts: List<Part>): MessageContent {
    val blocks = mutableListOf<MessageBlock>()
    val tools = mutableMapOf<String, ToolResult>()
    for (part in parts) {
        when (part) {
            is Part.Text -> if (part.block.value.isNotEmpty()) blocks.add(part.block)
            is Part.Call -> {
                blocks.add(part.block)
                tools[part.block.id] = waiting
            }
            is Part.Result -> Unit
        }
    }
    // Results may precede calls. The last matching result in transcript order wins.
    for (part in parts) if (part is Part.Result && part.id in tools) tools[part.id] = part.value
    return MessageContent(blocks, tools)
}

private fun JSONObject.activityPart(): Part? {
    val type = optString("type")
    if (type == "text" || type == "reasoning") {
        val text = opt("text") as? String ?: return null
        return Part.Text(MessageBlock.Text(text, type == "reasoning", false))
    }
    val id = opt("tool_call_id") as? String ?: return null
    if (has("tool_name") && opt("tool_name") !is String) return null
    return when (type) {
        "tool-call" -> Part.Call(MessageBlock.Tool(id, optString("tool_name").ifEmpty { "Tool" },
            opt("args").asPayload(), rewritten = false))
        "tool-result" -> Part.Result(id, activityResult())
        else -> null
    }
}

private fun Any?.asPayload(): Payload? =
    if (this == null || this == JSONObject.NULL) null else Payload(toString(), this is String)

private fun JSONObject.activityResult(): ToolResult {
    val raw = opt("result")
    val result = parseRecord(raw)
    val failed = opt("is_error") == true || result?.optString("status") == "failed"
    val completed = result?.optString("status") == "completed"
    val text = nestedText(result)
    val value = if (text.isNotEmpty()) Payload(text, false) else result?.opt("output").asPayload() ?: raw.asPayload()
    return ToolResult(value, failed, streaming = !failed && !completed, reasoning = "")
}

private fun transcriptParts(messages: JSONArray?): List<Part> {
    if (messages == null) return emptyList()
    val parts = mutableListOf<Part>()
    for (i in 0 until messages.length()) {
        val message = messages.optJSONObject(i) ?: continue
        if (!message.transcriptRole()) continue
        val content = message.optJSONArray("content") ?: continue
        for (j in 0 until content.length()) {
            content.optJSONObject(j)?.activityPart()?.let { parts.add(it) }
        }
    }
    return parts
}

private fun JSONObject.transcriptRole() = opt("role") == "assistant" || opt("role") == "tool"

internal fun parseRecord(value: Any?): JSONObject? = when (value) {
    null, JSONObject.NULL -> null
    is String -> if (value.isEmpty()) null else try { JSONObject(value) } catch (_: JSONException) { null }
    is JSONObject -> value
    else -> null
}

private fun nestedText(result: JSONObject?): String {
    val rows = result?.optJSONArray("content") ?: return ""
    return (0 until rows.length()).mapNotNull { i ->
        val inner = rows.optJSONObject(i)?.optJSONObject("content") ?: return@mapNotNull null
        if (inner.optString("type") == "text") (inner.opt("text") as? String).orEmpty() else null
    }.joinToString("\n\n")
}

internal class AcpStream private constructor(
    private val messages: Map<Long, List<Part>>,
    private val pending: String,
) {
    constructor() : this(emptyMap(), "")

    fun activity(): MessageContent = activity(messages.values.flatten())

    fun append(delta: String): AcpStream {
        val input = pending + delta
        val end = input.lastIndexOf('\n')
        if (end < 0) return AcpStream(messages, input)
        val updated = messages.toSortedMap()
        val edits = mutableMapOf<Long, MutableList<Part>>()
        for (line in input.substring(0, end).lineSequence()) {
            val record = parseRecord(line) ?: continue
            val number = (record.opt("message_index") as? Number)?.toDouble() ?: continue
            if (number !in 0.0..9_007_199_254_740_991.0 || number % 1.0 != 0.0 || !record.transcriptRole()) continue
            val part = record.optJSONObject("part")?.activityPart() ?: continue
            val index = number.toLong()
            val content = edits.getOrPut(index) { messages[index].orEmpty().toMutableList() }
            content.mergePart(part)
        }
        updated.putAll(edits)
        return AcpStream(updated, input.substring(end + 1))
    }
}

private fun MutableList<Part>.mergePart(part: Part) {
    val index = when (part) {
        is Part.Text -> {
            val previous = (lastOrNull() as? Part.Text)?.block
            if (previous != null && previous.reasoning == part.block.reasoning) {
                this[lastIndex] = Part.Text(previous.copy(value = previous.value + part.block.value))
            } else add(part)
            return
        }
        is Part.Call -> indexOfFirst { it is Part.Call && it.block.id == part.block.id }
        is Part.Result -> indexOfFirst { it is Part.Result && it.id == part.id }
    }
    if (index == -1) add(part) else this[index] = part
}
