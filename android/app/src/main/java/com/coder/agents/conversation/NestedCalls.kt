package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal data class NestedCall(
    val id: String,
    val messageId: Long,
    val bashId: String,
    val seq: Long,
    val name: String,
    val completed: Boolean,
    val args: Payload?,
    val result: Payload?,
    val rewritten: Boolean,
    val server: ServerRow? = null,
)

internal data class NestedRead(val messageId: Long, val bashIds: Set<String>)

internal data class NestedCallPage(val calls: List<NestedCall>, val nextPage: String?)

private val nestedUuid = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
private val nestedToolNames = mapOf(
    "builtin:ask_user_question" to "ask_user_question",
    "builtin:propose_plan" to "propose_plan",
    "builtin:$requestWorkspaceTool" to requestWorkspaceTool,
)

internal fun decodeNestedCalls(chatId: String, text: String): NestedCallPage {
    val page = JSONObject(text)
    return NestedCallPage(decodeNestedCalls(chatId, page.optJSONArray("calls")),
        (page.opt("next_page") as? String)?.takeIf { it.isNotEmpty() })
}

internal fun decodeNestedCalls(chatId: String, rows: JSONArray?): List<NestedCall> =
    if (rows == null) emptyList() else (0 until rows.length()).mapNotNull { index ->
        rows.optJSONObject(index)?.nestedCall(chatId)
    }

internal class NestedKey(val id: String, val messageId: Long, val bashId: String)

internal fun JSONObject.nestedKey(chatId: String): NestedKey? {
    val key = optJSONObject("key") ?: return null
    if (key.opt("chat_id") as? String != chatId) return null
    val id = key.opt("request_id") as? String ?: return null
    if (!nestedUuid.matches(id)) return null
    return NestedKey(id, key.integer("assistant_message_id") ?: return null, key.opt("provider_call_id") as? String ?: return null)
}

private fun JSONObject.nestedCall(chatId: String): NestedCall? {
    val key = nestedKey(chatId) ?: return null
    val name = nestedToolNames[opt("tool_id") as? String] ?: return null
    val result = optJSONObject("result")
    val completed = result != null && opt("state") as? String == "completed" &&
        result.opt("status") as? String == "completed" && !result.has("error")
    return NestedCall(key.id, key.messageId, key.bashId, integer("seq") ?: 0, name, completed,
        nestedArgs(), nestedResult(), opt("rewritten_by")?.let { it != JSONObject.NULL } == true, ServerRow(this))
}

internal fun JSONObject.integer(key: String): Long? {
    val value = opt(key) as? Number ?: return null
    val double = value.toDouble()
    if (!double.isFinite() || double % 1.0 != 0.0) return null
    return value.toLong()
}

private fun JSONObject.nestedArgs(): Payload? {
    val input = opt("input") as? JSONObject ?: return null
    if (input.length() == 2 && input.opt("omitted") is String && input.opt("bytes") is Number) return null
    return Payload(input.toString(), false)
}

private fun JSONObject.nestedResult(): Payload? {
    val user = opt("user_result")
    if (user != null && user != JSONObject.NULL) return nestedPayload(user)
    val result = optJSONObject("result") ?: return null
    val content = result.optJSONArray("content") ?: return null
    if (content.length() == 0) return null
    val first = content.optJSONObject(0) ?: return null
    return when (first.opt("type") as? String) {
        "json" -> nestedPayload(first.opt("json"))
        "text" -> (first.opt("text") as? String)?.let { Payload(it, false) }
        else -> null
    }
}

internal fun nestedPayload(value: Any?): Payload? = when (value) {
    null, JSONObject.NULL -> null
    is String -> Payload(value, false)
    is JSONObject, is JSONArray, is Number, is Boolean -> Payload(value.toString(), false)
    else -> null
}

internal suspend fun ConversationRequests.readNestedCalls(messageId: Long, get: suspend (HttpUrl) -> String): List<NestedCall> {
    val latest = linkedMapOf<String, NestedCall>()
    var page: String? = null
    repeat(5) {
        val decoded = decodeNestedCalls(chatId, get(nestedCalls(messageId, page)))
        for (call in decoded.calls) {
            val old = latest[call.id]
            if (old == null || call.seq > old.seq) latest[call.id] = call
        }
        page = decoded.nextPage ?: return latest.values.filter { it.completed }
    }
    return latest.values.filter { it.completed }
}

internal suspend fun ConversationState.withNestedCalls(
    requests: ConversationRequests,
    get: suspend (HttpUrl) -> String,
): ConversationState {
    val reads = nestedReads()
    if (reads.isEmpty() || nestedSearchStopped(null, false)) return this
    var next = this
    var olderReads = 0
    for (read in reads) {
        val lastTurn = isLastTurn(read.messageId)
        if (!lastTurn && olderReads >= 5) break
        val calls = try {
            requests.readNestedCalls(read.messageId, get)
        } catch (e: HttpFailure) {
            if (e.status == 403 || e.status == 404) return this
            throw e
        }
        next = next.withNested(read, calls)
        if (next.nestedSearchStopped(read, lastTurn)) break
        if (!lastTurn) olderReads++
    }
    return next
}

private fun ConversationState.nestedSearchStopped(read: NestedRead?, lastTurn: Boolean): Boolean {
    val history = QuestionHistory(shownMessages)
    val open = openQuestions(history.pending)
    val openMessage = open?.let { question ->
        messages.firstOrNull { message ->
            message.content.blocks.any { it is MessageBlock.Tool && it.id == question.id }
        }
    }
    if (open?.async == true && openMessage != null) {
        if (read == null) return nestedReads().all { openMessage.id > it.messageId }
        if (openMessage.id >= read.messageId) return true
    } else if (open != null && !open.async && read != null && !lastTurn) {
        return true
    }
    if (read == null) return false
    return nested.values.flatten().any { call ->
        call.messageId >= read.messageId && history.answered(call.id)
    }
}

private data class BashCall(
    val messageIndex: Int,
    val block: MessageBlock.Tool,
    val resultMessageIndex: Int?,
    val result: ToolResult?,
)

private fun bashCalls(messages: List<ChatMessage>): List<BashCall> {
    val calls = mutableListOf<BashCall>()
    for (index in messages.indices) {
        for (block in messages[index].content.blocks) {
            if (block !is MessageBlock.Tool || block.name != "bash" || block.providerExecuted) continue
            var resultMessage: Int? = null
            var result: ToolResult? = null
            for (later in index until messages.size) {
                if (later > index && messages[later].content.blocks.any {
                    it is MessageBlock.Tool && it.id == block.id
                }) break
                val candidate = messages[later].content.results[block.id]
                if (candidate != null) {
                    resultMessage = later
                    result = candidate
                    break
                }
            }
            calls += BashCall(index, block, resultMessage, result)
        }
    }
    return calls
}

internal fun ConversationState.endedBashCalls(messageId: Long): Set<String> {
    val index = messages.indexOfFirst { it.id == messageId }
    return bashCalls(messages).filter { it.messageIndex == index && it.result?.streaming == false }.mapTo(mutableSetOf()) { it.block.id }
}

private fun MessageBlock.Tool.hasNestedCommand(): Boolean {
    val raw = args?.raw ?: return false
    if (nestedToolNames.values.none { it in raw }) return false
    val command = args.fields()?.opt("command") as? String ?: return false
    return nestedToolNames.values.any { it in command }
}

internal fun findNestedReads(
    messages: List<ChatMessage>,
    covered: (Long, String) -> Boolean,
): List<NestedRead> {
    if (messages.isEmpty()) return emptyList()
    val calls = bashCalls(messages).groupBy { it.messageIndex }
    val reads = mutableListOf<NestedRead>()
    for (index in messages.indices.reversed()) {
        val message = messages[index]
        if (message.role != "assistant") continue
        val bashIds = calls[index].orEmpty().mapNotNullTo(linkedSetOf()) { call ->
            if (call.block.hasNestedCommand() && call.result?.let { !it.streaming && !it.failed } == true) {
                call.block.id
            } else null
        }
        if (bashIds.any { !covered(message.id, it) }) reads += NestedRead(message.id, bashIds)
    }
    return reads
}

internal fun mergeNestedMessages(
    messages: List<ChatMessage>,
    nested: Map<Long, List<NestedCall>>,
): List<ChatMessage> {
    if (nested.isEmpty()) return messages
    val calls = bashCalls(messages)
    val messageIndices = messages.mapIndexed { index, message -> message.id to index }.toMap()
    val valid = nested.values.flatten().mapNotNull { call ->
        if (!call.completed || call.rewritten && call.args == null) return@mapNotNull null
        val messageIndex = messageIndices[call.messageId] ?: return@mapNotNull null
        val bash = calls.firstOrNull {
            it.messageIndex == messageIndex && it.block.id == call.bashId && it.block.name == "bash"
        } ?: return@mapNotNull null
        call to bash
    }
    if (valid.isEmpty()) return messages

    val blocksByMessage = valid.groupBy { it.second.messageIndex }
    val resultsByMessage = valid.groupBy { it.second.resultMessageIndex ?: -1 }
    val updated = messages.mapIndexed { index, message ->
        var content = message.content
        for ((call, bash) in blocksByMessage[index].orEmpty()) {
            val existing = content.blocks.indexOfFirst { it is MessageBlock.Tool && it.id == call.id }
            val tool = MessageBlock.Tool(call.id, call.name, call.args, call.rewritten,
                startedAt = bash.block.startedAt)
            if (existing >= 0) {
                val old = content.blocks[existing] as MessageBlock.Tool
                if (old != tool) content = content.copy(blocks = content.blocks.toMutableList().apply {
                    set(existing, tool)
                })
                continue
            }
            val bashIndex = content.blocks.indexOfFirst {
                it is MessageBlock.Tool && it.id == bash.block.id && it.name == "bash"
            }
            if (bashIndex < 0) continue
            val managed = blocksByMessage[index].orEmpty().map { it.first.id }.toSet()
            var insertion = bashIndex + 1
            while (insertion < content.blocks.size) {
                val next = content.blocks[insertion] as? MessageBlock.Tool ?: break
                if (next.id !in managed) break
                insertion++
            }
            content = content.insertNestedTool(insertion, tool)
        }
        for ((call, bash) in resultsByMessage[index].orEmpty()) {
            val bashResult = bash.result ?: continue
            val result = ToolResult(call.result ?: bashResult.value, failed = false, streaming = false,
                reasoning = "", createdAt = bashResult.createdAt)
            content = content.copy(results = content.results + (call.id to result))
        }
        if (content == message.content) message else message.copy(content = content)
    }
    return if (updated.indices.all { updated[it] === messages[it] }) messages else updated
}

private fun MessageContent.insertNestedTool(index: Int, tool: MessageBlock.Tool): MessageContent {
    val blocks = blocks.toMutableList().apply { add(index, tool) }
    val work = workByBlock.mapKeys { (key, _) -> if (key >= index) key + 1 else key }
    return copy(blocks = blocks, workByBlock = work)
}
