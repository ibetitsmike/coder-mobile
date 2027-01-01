package com.coder.agents.conversation

import androidx.compose.runtime.Immutable
import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.optional
import com.coder.agents.wire.partTime
import java.time.Instant
import org.json.JSONArray
import org.json.JSONObject

internal data class ChatMessage(val id: Long, val role: String, val content: MessageContent, val queuedId: Long? = null,
    val usage: TokenUsage? = null, val model: String? = null, val draft: ComposerDraft? = null,
    val fileIds: List<String> = emptyList(), private val hiddenPrompt: Boolean = false,
    val createdAt: Instant? = null, val server: ServerRow? = null, val answerTo: String? = null) {
    // Empty prompts separate turns, but hidden metadata can also decode to zero blocks.
    val startsTurn get() = role == "user" && !hiddenPrompt
    val createdBy get() = server?.json?.optional("created_by")
}
internal data class QueuedMessage(val id: Long, val behavior: String, val content: MessageContent, val editing: Boolean,
    val model: String? = null, val draft: ComposerDraft? = null, val server: ServerRow? = null,
    val answerTo: String? = null)

@Immutable
internal class ServerRow(val json: JSONObject) {
    // Two rows with the same decoded content are the same message, regardless of JSON identity.
    override fun equals(other: Any?): Boolean = other is ServerRow
    override fun hashCode(): Int = 0
}

internal data class ConversationState(
    val chatId: String,
    val messages: List<ChatMessage>,
    val queue: List<QueuedMessage>,
    val hasMore: Boolean,
    val version: Long,
    val resetVersion: Long = version,
    val historyGeneration: Long = 0,
    val status: ChatStatus? = null,
    val live: MessageContent = MessageContent(),
    val error: TurnError? = null,
    val retry: TurnRetry? = null,
    val subagentStatus: Map<String, ChatStatus> = emptyMap(),
    val pending: PendingTurns = PendingTurns.seed(messages, queue),
    private val turnCompleted: Boolean = false,
    val promptRevision: Long = 0,
    val turnStartId: Long? = null,
    val catchUpDone: Boolean = false,
    /** The last frame's messages that are new since the stream caught up. */
    val arrived: List<ChatMessage> = emptyList(),
    val nested: Map<Long, List<NestedCall>> = emptyMap(),
    private val nestedCovered: Map<Long, Set<String>> = emptyMap(),
    val nestedUnavailable: Boolean = false,
) {
    val shownLive get() = if (pending.editedId == null) live else MessageContent()
    val shownMessages get() = pending.messages(messages)
    val shownQueue by lazy(LazyThreadSafetyMode.PUBLICATION) { pending.queue(queue) }

    // The live part stays until the stream is open again and repeats it.
    fun nextVisit() = copy(status = null, error = null, subagentStatus = emptyMap(), turnCompleted = false,
        catchUpDone = false, nestedUnavailable = false, pending = pending.withoutNotice())

    fun reopened() = copy(live = MessageContent(), retry = null, catchUpDone = false, pending = pending.withoutNotice())

    fun nestedReads(): List<NestedRead> = findNestedReads(messages) { messageId, bashId ->
        nestedCovered[messageId]?.contains(bashId) == true
    }

    fun isLastTurn(messageId: Long): Boolean {
        val lastTurn = messages.lastOrNull { it.startsTurn }?.id ?: return true
        return messageId > lastTurn
    }

    fun hasOpenNestedReadForLastTurn(): Boolean {
        if (nestedUnavailable) return false
        return nestedReads().any { isLastTurn(it.messageId) }
    }

    fun withNested(read: NestedRead, calls: List<NestedCall>): ConversationState {
        val latest = linkedMapOf<String, NestedCall>()
        for (call in nested[read.messageId].orEmpty() + calls) {
            val old = latest[call.id]
            if (old == null || call.seq > old.seq) latest[call.id] = call
        }
        val covered = nestedCovered[read.messageId].orEmpty() + read.bashIds
        return copy(
            nested = nested + (read.messageId to latest.values.toList()),
            nestedCovered = nestedCovered + (read.messageId to covered),
        ).mergeNested()
    }

    internal fun retainNested(other: ConversationState): ConversationState = copy(
        nested = other.nested,
        nestedCovered = other.nestedCovered,
        nestedUnavailable = other.nestedUnavailable,
    )

    internal fun mergeNested(): ConversationState = copy(messages = mergeNestedMessages(messages, nested))

    fun older(page: JSONObject, requested: ConversationState): ConversationState {
        if (requested.resetVersion != resetVersion || requested.historyGeneration != historyGeneration) return this
        val before = messages.firstOrNull()?.id ?: return this
        val earlier = page.messages().filter { it.id < before }
        return copy(messages = earlier + messages, hasMore = earlier.isNotEmpty() && page.optBoolean("has_more"),
            turnStartId = page.turnStartId()?.takeIf { earlier.isNotEmpty() } ?: turnStartId).mergeNested()
    }

    fun frame(text: String, now: Long = monotonicMillis()): ConversationState {
        val events = JSONArray(text)
        var state = if (arrived.isEmpty()) this else copy(arrived = emptyList())
        var changed: MutableList<ChatMessage>? = null
        var fresh: MutableList<ChatMessage>? = null
        fun history() = changed ?: messages.toMutableList().also { changed = it }
        for (index in 0 until events.length()) {
            val event = events.getJSONObject(index)
            val type = event.getString("type")
            val id = event.optional("chat_id")
            val status = event.optJSONObject("status")?.optional("status")?.let(ChatStatus::of)
            if (!id.isNullOrEmpty() && id != chatId) {
                if (type == "status" && status != null) state = state.copy(subagentStatus = state.subagentStatus + (id to status))
                continue
            }
            if (type == "message_part") {
                if (state.turnCompleted) continue
                val part = event.optJSONObject("message_part")?.optJSONObject("part") ?: continue
                state = state.copy(live = state.live.append(part, streaming = true), retry = null)
                continue
            }
            val version = event.optLong("snapshot_version")
            if (version > state.version) state = state.copy(version = version)
            state = when (type) {
                "message" -> {
                    val message = event.optJSONObject("message")?.message() ?: continue
                    val rows = changed ?: messages
                    val position = rows.binarySearchBy(message.id) { it.id }
                    val replaced = rows.getOrNull(position)
                    if (replaced != message) {
                        if (position < 0) history().add(-position - 1, message) else history()[position] = message
                        if (message.role == "user" || replaced?.role == "user") {
                            state = state.copy(promptRevision = state.promptRevision + 1)
                        }
                    }
                    if (position >= 0) fresh?.replaceAll { if (it.id == message.id) message else it }
                    else if (state.catchUpDone) fresh = (fresh ?: mutableListOf()).also { it += message }
                    state.copy(pending = state.pending.message(message, changed ?: messages),
                        live = if (message.role == "assistant") MessageContent() else state.live, retry = null)
                }
                "queue_update" -> event.queue().let { state.copy(queue = it, pending = state.pending.stored(it, version, now)) }
                "history_reset" -> {
                    val from = event.optJSONObject("history_reset")?.getLong("from_message_id") ?: continue
                    if (version <= state.resetVersion) continue
                    history().removeAll { it.id >= from }
                    fresh?.removeAll { it.id >= from }
                    state.copy(resetVersion = version, live = MessageContent(), promptRevision = state.promptRevision + 1)
                }
                "preview_reset" -> state.copy(live = MessageContent())
                "status" -> if (status == null) state else state.copy(
                    catchUpDone = true, status = status, turnCompleted = status.finished,
                    error = state.error.takeIf { status == ChatStatus.Error }, retry = null,
                )
                "error" -> state.copy(catchUpDone = true, status = ChatStatus.Error,
                    error = TurnError.decode(event.optJSONObject("error")) ?: TurnError(null),
                    live = MessageContent(), retry = null, turnCompleted = false)
                "retry" -> {
                    val retry = event.optJSONObject("retry") ?: continue
                    state.copy(live = MessageContent(), retry = TurnRetry(retry.optInt("attempt").coerceAtLeast(1),
                        retry.optional("error").orEmpty().trim(), retry.optional("retrying_at"),
                        retry.filled("kind"), retry.filled("provider")))
                }
                else -> state
            }
        }
        if (changed == null && fresh == null) return state
        return state.copy(messages = changed ?: messages, arrived = fresh ?: emptyList()).mergeNested()
    }

    companion object {
        fun seed(chatId: String, page: JSONObject) = ConversationState(chatId, page.messages(), page.queue(),
            page.optBoolean("has_more"), page.optLong("snapshot_version"), turnStartId = page.turnStartId())
    }
}

private fun JSONObject.message(): ChatMessage {
    val id = getLong("id")
    val role = getString("role")
    val parts = optJSONArray("content")
    val answer = if (role == "user") parts?.let(::answerParts) else null
    val shownParts = answer?.second ?: parts
    val draft = if (role == "user" && id > 0 && !id.isPendingId()) parts?.editableDraft(history = true) else null
    return ChatMessage(id, role, shownParts.content(), if (isNull("queued_message_id")) null else getLong("queued_message_id"),
        contextUsage(), optional("model_config_id"), draft, parts.referencedChatFiles(),
        role == "user" && parts.hidesTurn(), partTime("created_at"), ServerRow(this), answer?.first)
}

private fun JSONArray?.hidesTurn(): Boolean {
    if (this == null || length() == 0) return false
    var metadata = true
    var provider = true
    for (index in 0 until length()) {
        val part = optJSONObject(index) ?: return false
        when (part.optString("type")) {
            "tool-result" -> {
                metadata = false
                if (part.opt("provider_executed") != true) return false
            }
            "context-file", "skill" -> provider = false
            else -> return false
        }
    }
    return metadata || provider
}

private fun JSONObject.messages(): List<ChatMessage> {
    val rows = getJSONArray("messages")
    return List(rows.length()) { rows.getJSONObject(it).message() }.distinctBy { it.id }.sortedBy { it.id }
}

private fun JSONObject.queue(): List<QueuedMessage> {
    val rows = optJSONArray("queued_messages") ?: return emptyList()
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        val parts = row.optJSONArray("content")
        val answer = parts?.let(::answerParts)
        QueuedMessage(row.getLong("id"), row.getString("busy_behavior"), (answer?.second ?: parts).content(),
            !row.isNull("editing_since"), row.optional("model_config_id"),
            parts?.editableDraft(), ServerRow(row), answer?.first)
    }
}

private fun JSONObject.turnStartId(): Long? =
    if (has("turn_start_id") && !isNull("turn_start_id")) getLong("turn_start_id") else null
