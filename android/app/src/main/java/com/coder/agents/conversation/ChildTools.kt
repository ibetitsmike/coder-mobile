package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.validResourceId
import org.json.JSONObject

internal enum class ChildAction { Spawn, Wait, Message, Interrupt }
internal enum class ChildVariant(val key: String) {
    General("general"), Explore("explore"), ComputerUse("computer_use")
}

internal data class ChildTool(
    val action: ChildAction,
    val variant: ChildVariant,
    val chatId: String,
    val title: String?,
    val modelId: String?,
    val reasoningEffort: String?,
) {
    val target get() = chatId.takeWhile { it != '?' && !it.isWhitespace() }
        .takeIf { validResourceId(it) && safeChatId.matches(it) }
}

private val safeChatId = Regex("[A-Za-z0-9._~-]+")

internal fun childAction(name: String?): ChildAction? = when (name) {
    "spawn_agent", "spawn_explore_agent", "spawn_computer_use_agent", "spawn_subagent" -> ChildAction.Spawn
    "wait_agent" -> ChildAction.Wait
    "message_agent" -> ChildAction.Message
    "interrupt_agent", "close_agent" -> ChildAction.Interrupt
    else -> null
}

private fun JSONObject?.field(key: String) = string(key).trim().ifEmpty { null }

private fun JSONObject?.variant(key: String): ChildVariant? {
    val value = field(key)?.lowercase() ?: return null
    return ChildVariant.entries.firstOrNull { it.key == value }
}

private fun nameVariant(name: String) = when (name) {
    "spawn_explore_agent" -> ChildVariant.Explore
    "spawn_computer_use_agent" -> ChildVariant.ComputerUse
    else -> null
}

internal class ChildTools(
    messages: List<ChatMessage>,
    results: Map<String, ToolResult>,
    live: Map<String, ToolResult> = emptyMap(),
) {
    private val variants = mutableMapOf<String, ChildVariant>()
    private val titles = mutableMapOf<String, String>()

    init {
        for (message in messages) for (block in message.content.blocks) {
            if (block !is MessageBlock.Tool) continue
            val child = describe(block, results[block.id] ?: live[block.id]) ?: continue
            if (child.chatId.isEmpty()) continue
            variants[child.chatId] = child.variant
            child.title?.let { titles[child.chatId] = it }
        }
    }

    fun describe(tool: MessageBlock.Tool, result: ToolResult?): ChildTool? {
        val action = childAction(tool.name) ?: return null
        return describe(action, tool.name, tool.args.fields(), result?.value.fields())
    }

    fun describe(action: ChildAction, name: String, args: JSONObject?, value: JSONObject?): ChildTool {
        val chatId = value.field("chat_id") ?: args.field("chat_id").orEmpty()
        val variant = value.variant("type") ?: args.variant("type")
            ?: value.variant("subagent_type") ?: args.variant("subagent_type")
            ?: nameVariant(name) ?: variants[chatId] ?: ChildVariant.General
        return ChildTool(
            action = action,
            variant = variant,
            chatId = chatId,
            title = value.field("title") ?: args.field("title") ?: titles[chatId],
            modelId = if (action == ChildAction.Spawn) args.field("model_config_id") else null,
            reasoningEffort = if (action == ChildAction.Spawn) args.field("reasoning_effort")?.lowercase() else null,
        )
    }
}

internal data class ChildStatus(val running: Boolean, val failed: Boolean, val timeout: Boolean, val success: Boolean)

internal fun childStatus(result: ToolResult?, output: JSONObject?, running: Boolean, override: ChatStatus?): ChildStatus {
    val status = override?.wire.orEmpty().ifEmpty { output.string("status").ifEmpty { output.string("subagent_status") } }
        .trim().lowercase()
    val failed = result?.failed == true || status == "error"
    val success = status == "completed" || status == "reported"
    val ended = success || failed || status == "waiting" || status == "terminated" || status == "paused"
    val timeout = output?.opt("timed_out") == true || failed && (
        output.string("error").contains("timed out", ignoreCase = true) ||
            result?.value?.takeIf { it.acceptsDelta }?.raw?.contains("timed out", ignoreCase = true) == true)
    return ChildStatus(running && !ended, failed, timeout, success)
}
