package com.coder.agents.conversation

import com.coder.agents.wire.optional
import com.coder.agents.wire.partTime
import java.time.Instant
import org.json.JSONArray
import org.json.JSONObject

internal sealed interface MessageBlock {
    data object Citations : MessageBlock
    data class Text(val value: String, val reasoning: Boolean, val narration: Boolean, val beforeTool: Boolean = false,
        val live: Boolean = false, val startedAt: Instant? = null) : MessageBlock
    data class Tool(val id: String, val name: String, val args: Payload?, val rewritten: Boolean,
        val providerExecuted: Boolean = false, val pages: List<SourceLink> = emptyList(),
        val commandSummary: String = "", val startedAt: Instant? = null, val live: Boolean = false,
        val workspaceAlias: String? = null, val mcpServerConfigId: String? = null) : MessageBlock
    data class Reference(val type: String, val label: String, val attachment: ChatAttachment? = null,
        val upload: WorkspaceUpload? = null) : MessageBlock
}

// A file the user sent into the chat's workspace.
internal data class WorkspaceUpload(val name: String, val path: String, val size: Long)

internal data class Payload(val raw: String, val acceptsDelta: Boolean)

internal data class ToolResult(
    val value: Payload?,
    val failed: Boolean,
    val streaming: Boolean,
    val reasoning: String,
    val createdAt: Instant? = null,
    val acp: AcpStream? = null,
    val mcpServerConfigId: String? = null,
    val media: ToolMedia? = null,
    val name: String? = null,
)

internal data class MessageContent(
    val blocks: List<MessageBlock> = emptyList(),
    val results: Map<String, ToolResult> = emptyMap(),
    val sources: List<SourceLink> = emptyList(),
    val markdown: String? = null,
    val workByBlock: Map<Int, WorkSummary> = emptyMap(),
    val workspaceChanges: Map<String, String> = emptyMap(),
) {
    fun append(part: JSONObject, streaming: Boolean, index: Int = blocks.size): MessageContent {
        val type = part.getString("type")
        return when (type) {
            "text", "reasoning" -> {
                val text = part.optional("text").orEmpty()
                val reasoning = type == "reasoning"
                val startedAt = if (reasoning && streaming) part.partTime("created_at") else null
                val narration = !reasoning && part.optBoolean("narration")
                val trailing = !reasoning && blocks.lastOrNull() == MessageBlock.Citations
                val head = if (trailing) blocks.dropLast(1) else blocks
                val last = head.lastOrNull() as? MessageBlock.Text
                val next = if (last != null && !last.beforeTool && last.reasoning == reasoning && last.narration == narration) {
                    head.dropLast(1) + last.copy(value = last.value + text,
                        startedAt = last.startedAt?.let { if (startedAt != null && startedAt < it) startedAt else it } ?: startedAt)
                } else if (text.isBlank()) return this
                else head + MessageBlock.Text(text, reasoning, narration, live = streaming, startedAt = startedAt)
                if (reasoning) copy(blocks = next).recordWork(part, streaming)
                else if (trailing) copy(blocks = next + MessageBlock.Citations)
                else copy(blocks = next)
            }
            "tool-call", "tool-result" -> {
                val hidden = part.optBoolean("provider_executed") && part.optional("tool_name") != "web_search"
                val timed = if (streaming || hidden) recordWork(part, streaming, search = hidden && type == "tool-result") else this
                if (!hidden) timed.tool(part, type, index, streaming)
                else if (type == "tool-call") timed.markProviderCall() else timed
            }
            "source" -> source(part, streaming)
            "file" -> {
                val file = ChatAttachment.decode(part) ?: return this
                copy(blocks = blocks + MessageBlock.Reference(type, file.name ?: type, file))
            }
            "file-reference" -> if (streaming) this else {
                val label = FileReference.decode(part)?.title ?: part.optional("file_name") ?: type
                copy(blocks = blocks + MessageBlock.Reference(type, label))
            }
            "workspace-file-reference" -> if (streaming) this else {
                val path = part.optional("workspace_file_path").orEmpty()
                val name = part.optional("workspace_file_name")?.takeIf { it.isNotBlank() } ?: path.substringAfterLast('/').ifEmpty { type }
                copy(blocks = blocks + MessageBlock.Reference(type, name, upload = WorkspaceUpload(name, path, part.optLong("workspace_file_size"))))
            }
            "context-file", "skill", "hook-context" -> this
            else -> {
                if (streaming && type in durableOnly) return this
                val label = sequenceOf("file_name", "skill_name", "text")
                    .mapNotNull { part.optional(it) }.firstOrNull { it.isNotBlank() } ?: type
                copy(blocks = blocks + MessageBlock.Reference(type, label))
            }
        }
    }

    private fun recordWork(part: JSONObject, streaming: Boolean, search: Boolean = false): MessageContent {
        val index = if (streaming) -1 else blocks.lastIndex
        val prior = workByBlock[index] ?: WorkSummary.Empty
        val times = when {
            streaming && (search || prior.start != null) -> prior
            !streaming && part.optString("type") == "reasoning" -> prior.include(part.partTime("created_at")).include(part.partTime("completed_at"))
            else -> prior.include(part.partTime("created_at"))
        }
        val next = if (!search) times else times.copy(hiddenSteps = if (streaming) 1 else times.hiddenSteps + 1)
        if (next == prior) return this
        return copy(workByBlock = workByBlock + (index to next))
    }

    private fun markProviderCall(): MessageContent {
        val position = blocks.indexOfLast { it != MessageBlock.Citations }
        val text = blocks.getOrNull(position) as? MessageBlock.Text ?: return this
        if (text.reasoning || text.beforeTool) return this
        return copy(blocks = blocks.toMutableList().apply { set(position, text.copy(beforeTool = true)) })
    }

    private fun source(part: JSONObject, streaming: Boolean): MessageContent {
        val url = part.optional("url")?.takeIf { it.isNotBlank() } ?: return this
        val id = part.optional("tool_call_id")
        val index = if (id.isNullOrEmpty()) -1 else blocks.indexOfFirst { it is MessageBlock.Tool && it.id == id }
        val title = part.optional("title").orEmpty()
        if (index < 0) {
            val duplicate = sources.any { it.url == url }
            if (duplicate && streaming) return this
            return copy(
                blocks = if (blocks.lastOrNull() == MessageBlock.Citations) blocks else blocks + MessageBlock.Citations,
                sources = if (duplicate) sources else sources + SourceLink(url, title.ifBlank { url }),
            )
        }
        val tool = blocks[index] as MessageBlock.Tool
        if (tool.pages.any { it.url == url }) return this
        val updated = tool.copy(pages = tool.pages + SourceLink(url, title))
        return copy(blocks = blocks.toMutableList().apply { set(index, updated) })
    }

    private fun tool(part: JSONObject, type: String, index: Int, streaming: Boolean): MessageContent {
        val name = part.optional("tool_name")?.takeIf { it.isNotEmpty() }
        val call = type == "tool-call"
        val id = part.optional("tool_call_id")?.takeIf { it.isNotEmpty() } ?: if (streaming) {
            blocks.filterIsInstance<MessageBlock.Tool>().firstOrNull {
                it.name == name && (if (call) it.args == null else it.id !in results)
            }?.id ?: "$type-$index"
        } else "$type-$index"
        val position = blocks.indexOfFirst { it is MessageBlock.Tool && it.id == id }
        val old = blocks.getOrNull(position) as? MessageBlock.Tool
        if (call) {
            val alias = if (name != null && name.lastIndexOf("__") > 0 && !part.optional("mcp_server_config_id").isNullOrBlank()) {
                workspaceAliases[name.substringAfterLast("__")]
            } else old?.workspaceAlias
            val summary = part.optJSONArray("parsed_commands")?.let(::summarizeParsedCommands) ?: old?.commandSummary.orEmpty()
            val startedAt = if (part.isNull("created_at")) old?.startedAt else part.partTime("created_at")
            val tool = MessageBlock.Tool(id, name ?: old?.name ?: "Tool", part.payload("args", old?.args),
                part.optBoolean("hook_rewritten", old?.rewritten ?: false),
                part.optBoolean("provider_executed", old?.providerExecuted ?: false), old?.pages.orEmpty(), summary, startedAt, live = streaming, workspaceAlias = alias,
                mcpServerConfigId = part.optional("mcp_server_config_id") ?: old?.mcpServerConfigId)
            return copy(blocks = if (position < 0) blocks + tool else blocks.toMutableList().apply { set(position, tool) })
        }
        if (part.optBoolean("result_reset")) return copy(results = results - id)
        val previous = results[id]
        val final = part.has("result") || part.optBoolean("is_error") || !streaming
        val reasoning = part.optional("reasoning_delta").orEmpty()
        if (!final && reasoning.isEmpty() && part.optional("result_delta").isNullOrEmpty()) return this
        val delta = part.opt("result_delta") as? String
        val wait = (name ?: old?.name)?.let { it == AcpAction.Wait.tool } ?: (previous?.acp != null)
        val acp = when {
            final || !wait -> null
            delta == null -> previous?.acp
            else -> (previous?.acp ?: AcpStream()).append(delta)
        }
        val media = if (final) part.toolMedia(name ?: old?.name, id) else null
        val result = ToolResult(
            value = if (acp != null) null else if (media != null) part.resultWithoutMedia() else part.payload("result", previous?.value),
            failed = previous?.failed == true || part.toolFailed(name ?: old?.name),
            streaming = !final,
            reasoning = if (final) "" else previous?.reasoning.orEmpty() + reasoning,
            createdAt = part.partTime("created_at") ?: previous?.createdAt,
            acp = acp,
            mcpServerConfigId = part.optional("mcp_server_config_id") ?: previous?.mcpServerConfigId,
            media = media,
            name = name ?: old?.name ?: previous?.name,
        )
        val toolName = name ?: old?.name ?: previous?.name
        val invalidate = streaming && final && toolName != null && toolName.isWorkspaceTool() && id !in workspaceChanges
        return copy(results = results + (id to result),
            workspaceChanges = if (invalidate) workspaceChanges + (id to toolName) else workspaceChanges)
    }
}

private val workspaceAliases = listOf("execute", "process_output", "process_signal", "read_file", "edit_files", "write_file")
    .associateBy { "coder_workspace_$it" }
private val durableOnly = setOf("skill-invocation", "hook-notice")

private fun JSONObject.toolFailed(name: String?): Boolean {
    (opt("is_error") as? Boolean)?.let { return it }
    if (toolError() == null) return false
    val result = optJSONObject("result")
    val status = (result?.optional("status") ?: result?.optional("subagent_status"))?.lowercase()
    return childAction(name) == null || (status != "completed" && status != "reported")
}

private fun JSONObject.payload(key: String, previous: Payload?): Payload? {
    if (has(key)) {
        val value = get(key)
        return Payload(value.toString(), value is String)
    }
    val delta = optional("${key}_delta")
    if (delta.isNullOrEmpty() || previous?.acceptsDelta == false) return previous
    return Payload(previous?.raw.orEmpty() + delta, true)
}

internal fun JSONArray?.content(): MessageContent {
    var content = MessageContent()
    if (this == null) return content
    val markdown = mutableListOf<String>()
    for (i in 0 until length()) {
        val part = getJSONObject(i)
        content = content.append(part, streaming = false, index = i)
        if (part.optional("type") == "text") {
            val text = part.optional("text").orEmpty()
            if (markdown.isNotEmpty() || text.isNotBlank()) markdown.add(text)
        }
    }
    if (markdown.isEmpty()) return content
    return content.copy(markdown = markdown.singleOrNull() ?: markdown.joinToString(""))
}
