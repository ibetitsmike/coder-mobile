package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class PendingTurn(
    val token: Long,
    val message: ChatMessage? = null,
    val row: QueuedMessage? = null,
    val change: QueueChange? = null,
    val editedId: Long? = null,
    val accepted: AcceptedSend? = null,
) {
    val isSend get() = change == null && editedId == null

    fun sent(content: MessageContent, answerTo: String?): Boolean {
        if (!isSend || accepted?.result != null) return false
        return if (message != null) message.content == content && message.answerTo == answerTo
        else row?.content == content && row.answerTo == answerTo
    }
}

/** The message or queued row that the reply to a send names. */
internal data class SendResult(val message: Long?, val row: Long?) {
    fun isMessage(other: ChatMessage) = message == other.id || row != null && row == other.queuedId

    companion object {
        /** Null when the reply names nothing, as from an older server. */
        fun decode(reply: String): SendResult? = try {
            val body = JSONObject(reply)
            fun id(key: String) = body.optJSONObject(key)?.optLong("id")?.takeIf { it > 0 }
            SendResult(id("message"), id("queued_message")).takeIf { it.message != null || it.row != null }
        } catch (_: JSONException) {
            null
        }
    }
}

/** [version] is the newest the stream had brought when the reply came, [at] is in [monotonicMillis]. */
internal data class AcceptedSend(val result: SendResult?, val version: Long, val at: Long)

internal const val unconfirmedSendDelay = 5_000L

internal fun monotonicMillis() = System.nanoTime() / 1_000_000

internal data class PendingTurns(
    private val highestMessage: Long,
    private val received: Set<Long>,
    private val delivered: Set<Long>,
    private val entries: List<PendingTurn> = emptyList(),
    val nextId: Long = firstPendingId,
    private val unconfirmed: List<SendResult> = emptyList(),
) {
    /** A message that the server accepted did not appear. */
    val lostSend get() = unconfirmed.isNotEmpty()

    val editedId get() = entries.firstNotNullOfOrNull { it.editedId }

    fun messages(stored: List<ChatMessage>): List<ChatMessage> {
        if (entries.none { it.message != null }) return stored
        val from = editedId
        val before = if (from == null) stored else stored.takeWhile { it.id < from }
        return before + entries.mapNotNull { it.message }
    }

    fun queue(stored: List<QueuedMessage>): List<QueuedMessage> {
        var shown = stored
        for ((_, _, row, change) in entries) {
            shown = when (change) {
                is QueueChange.Delete -> shown.filterNot { it.id == change.id }
                is QueueChange.Edit -> shown.map {
                    when {
                        it.id == change.id -> row!!
                        change.editing && it.editing -> it.copy(editing = false)
                        else -> it
                    }
                }
                is QueueChange.Promote -> shown.filterNot { it.id == change.id }.append(row!!)
                null -> if (row == null) shown else shown.append(row)
            }
        }
        return if (shown.any { it.id in delivered }) shown.filterNot { it.id in delivered } else shown
    }

    fun send(input: TurnInput, afterTurn: Boolean, active: Boolean, stored: List<QueuedMessage>,
        attachments: List<DraftFile> = emptyList()): PendingTurns {
        val parts = input.pendingParts(attachments)
        val (content, answerTo) = parts.pendingContent()
        val row = QueuedMessage(nextId, if (afterTurn) "queue" else "steer", content, false, input.model,
            answerTo = answerTo)
        val rows = queue(stored).append(row)
        val batch = rows.filter { it.behavior == "steer" }.ifEmpty { rows.take(1) }
        val queued = active || entries.any { it.message != null } || row !in batch || batch.any { it.editing }
        val entry = if (queued) PendingTurn(nextId, row = row)
            else PendingTurn(nextId, message = ChatMessage(nextId, "user", row.content, answerTo = answerTo))
        return copy(entries = entries + entry, nextId = nextId - 1, unconfirmed = emptyList())
    }

    fun edit(id: Long, input: TurnInput, attachments: List<DraftFile> = emptyList()): PendingTurns {
        val (content, answerTo) = input.pendingParts(attachments).pendingContent()
        val message = ChatMessage(nextId, "user", content, answerTo = answerTo)
        val entry = PendingTurn(nextId, message = message, editedId = id)
        return copy(entries = entries.filter { it.change != null } + entry, nextId = nextId - 1, unconfirmed = emptyList())
    }

    fun change(action: QueueChange, stored: List<QueuedMessage>, attachments: List<DraftFile> = emptyList()): PendingTurns {
        val target = queue(stored).firstOrNull { it.id == action.id && !it.id.isPendingId() } ?: return this
        val replacement = when (action) {
            is QueueChange.Delete -> null
            is QueueChange.Promote -> target.copy(behavior = "steer", editing = false)
            is QueueChange.Edit -> {
                val parts = action.input?.pendingParts(attachments)
                val shown = parts?.pendingContent()
                target.copy(editing = action.editing, content = shown?.first ?: target.content,
                    draft = if (parts == null) target.draft else parts.editableDraft())
            }
        }
        val kept = entries.filterNot {
            it.change?.id == action.id || (action is QueueChange.Edit && action.editing &&
                it.change is QueueChange.Edit && it.change.editing)
        }
        return copy(entries = kept + PendingTurn(nextId, row = replacement, change = action), nextId = nextId - 1)
    }

    fun failed(token: Long) = copy(entries = entries.filterNot { it.token == token })

    fun withoutNotice() = if (lostSend) copy(unconfirmed = emptyList()) else this

    /** The stream can bring the result before the reply that names it. */
    fun accepted(token: Long, send: AcceptedSend, stored: List<ChatMessage>): PendingTurns {
        val result = send.result
        if (result != null && (result.row in received || stored.any(result::isMessage))) return failed(token)
        return copy(entries = entries.map { if (it.token == token && it.isSend) it.copy(accepted = send) else it })
    }

    fun message(message: ChatMessage, stored: List<ChatMessage>): PendingTurns {
        val id = message.queuedId
        val edited = editedId
        val fresh = if (id == null) message.id > highestMessage else id !in received
        val unnamed = entries.filterNot { it.accepted?.result?.isMessage(message) == true }
        return copy(
            highestMessage = maxOf(message.id, highestMessage),
            received = if (id != null) received + id else received,
            delivered = if (id != null) delivered + id else delivered,
            entries = when {
                message.role != "user" -> entries
                edited != null && message.id > edited && stored.binarySearchBy(edited) { it.id } < 0 ->
                    unnamed.filterNot { it.editedId == edited }
                fresh && unnamed.size == entries.size -> entries.withoutSend(message.content, message.answerTo)
                else -> unnamed
            },
            unconfirmed = unconfirmed.filterNot { it.isMessage(message) },
        )
    }

    /**
     * A queue with a [version] follows every message up to it. An accepted send that is still missing from a later one
     * is gone. The reply has no version, so a queue read before the send can come after it: soon after the reply a
     * missing send is no sign yet.
     */
    fun stored(queue: List<QueuedMessage>, version: Long, now: Long): PendingTurns {
        val ids = queue.map { it.id }.toSet()
        val named = entries.mapNotNull { it.accepted?.result?.row }
        val waiting = queue.filter { it.id !in received && it.id !in named }
            .fold(entries.filterNot { it.accepted?.result?.row in ids }) { left, row -> left.withoutSend(row.content, row.answerTo) }
        val (lost, kept) = waiting.partition {
            it.accepted != null && version > it.accepted.version && now - it.accepted.at >= unconfirmedSendDelay
        }
        val remaining = kept.filterNot { entry ->
            val change = entry.change ?: return@filterNot false
            val row = queue.firstOrNull { it.id == change.id } ?: return@filterNot true
            when (change) {
                is QueueChange.Promote -> row.behavior == "steer"
                is QueueChange.Edit -> row.editing == change.editing
                is QueueChange.Delete -> false
            }
        }
        return copy(received = received + ids, entries = remaining,
            unconfirmed = (unconfirmed + lost.mapNotNull { it.accepted?.result }).filterNot { it.row in ids })
    }

    companion object {
        fun seed(messages: List<ChatMessage>, queue: List<QueuedMessage>): PendingTurns {
            val delivered = messages.mapNotNull { it.queuedId }.toSet()
            return PendingTurns(messages.maxOfOrNull { it.id } ?: 0, delivered + queue.map { it.id }, delivered)
        }
    }
}

private fun List<PendingTurn>.withoutSend(content: MessageContent, answerTo: String?): List<PendingTurn> {
    val match = firstOrNull { it.sent(content, answerTo) } ?: return this
    return this - match
}

private fun JSONArray.pendingContent(): Pair<MessageContent, String?> {
    val answer = answerParts(this)
    return (answer?.second ?: this).content() to answer?.first
}

private fun TurnInput.pendingParts(attachments: List<DraftFile>) = content().apply {
    if (files.isEmpty()) return@apply
    val info = attachments.associateBy({ it.result }, { it.info })
    for (index in 0 until length()) {
        val part = getJSONObject(index)
        if (part.getString("type") != "file") continue
        val file = info[UploadedFile.Chat(part.getString("file_id"))] ?: continue
        part.put("name", file.name).put("media_type", file.media)
    }
}

private fun List<QueuedMessage>.append(row: QueuedMessage): List<QueuedMessage> {
    if (row.behavior != "steer") return this + row
    val (steer, after) = partition { it.behavior == "steer" }
    return steer + row + after
}
