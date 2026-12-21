package com.coder.agents.conversation

internal data class PendingTurn(
    val token: Long,
    val message: ChatMessage? = null,
    val row: QueuedMessage? = null,
    val change: QueueChange? = null,
    val editedId: Long? = null,
)

internal data class PendingTurns(
    private val highestMessage: Long,
    private val received: Set<Long>,
    private val delivered: Set<Long>,
    private val entries: List<PendingTurn> = emptyList(),
    val nextId: Long = firstPendingId,
) {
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
        val row = QueuedMessage(nextId, if (afterTurn) "queue" else "steer", input.pendingParts(attachments).content(), false, input.model)
        val rows = queue(stored).append(row)
        val batch = rows.filter { it.behavior == "steer" }.ifEmpty { rows.take(1) }
        val queued = active || entries.any { it.message != null } || row !in batch || batch.any { it.editing }
        val entry = if (queued) PendingTurn(nextId, row = row)
            else PendingTurn(nextId, message = ChatMessage(nextId, "user", row.content))
        return copy(entries = entries + entry, nextId = nextId - 1)
    }

    fun edit(id: Long, input: TurnInput, attachments: List<DraftFile> = emptyList()): PendingTurns {
        val message = ChatMessage(nextId, "user", input.pendingParts(attachments).content())
        val entry = PendingTurn(nextId, message = message, editedId = id)
        return copy(entries = entries.filter { it.change != null } + entry, nextId = nextId - 1)
    }

    fun change(action: QueueChange, stored: List<QueuedMessage>, attachments: List<DraftFile> = emptyList()): PendingTurns {
        val target = queue(stored).firstOrNull { it.id == action.id && !it.id.isPendingId() } ?: return this
        val replacement = when (action) {
            is QueueChange.Delete -> null
            is QueueChange.Promote -> target.copy(behavior = "steer", editing = false)
            is QueueChange.Edit -> {
                val parts = action.input?.pendingParts(attachments)
                target.copy(editing = action.editing, content = parts?.content() ?: target.content,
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

    fun message(message: ChatMessage, stored: List<ChatMessage>): PendingTurns {
        val id = message.queuedId
        val edited = editedId
        val fresh = if (id == null) message.id > highestMessage else id !in received
        return copy(
            highestMessage = maxOf(message.id, highestMessage),
            received = if (id != null) received + id else received,
            delivered = if (id != null) delivered + id else delivered,
            entries = when {
                message.role != "user" -> entries
                edited != null && message.id > edited && stored.binarySearchBy(edited) { it.id } < 0 ->
                    entries.filterNot { it.editedId == edited }
                fresh -> acknowledge(1)
                else -> entries
            },
        )
    }

    fun stored(queue: List<QueuedMessage>): PendingTurns {
        val ids = queue.map { it.id }.toSet()
        val remaining = acknowledge(ids.count { it !in received }).filterNot { entry ->
            val change = entry.change ?: return@filterNot false
            val row = queue.firstOrNull { it.id == change.id } ?: return@filterNot true
            when (change) {
                is QueueChange.Promote -> row.behavior == "steer"
                is QueueChange.Edit -> row.editing == change.editing
                is QueueChange.Delete -> false
            }
        }
        return copy(received = received + ids, entries = remaining)
    }

    private fun acknowledge(count: Int): List<PendingTurn> {
        var left = count
        if (left == 0) return entries
        return entries.filterNot {
            val remove = it.change == null && it.editedId == null && left > 0
            if (remove) left--
            remove
        }
    }

    companion object {
        fun seed(messages: List<ChatMessage>, queue: List<QueuedMessage>): PendingTurns {
            val delivered = messages.mapNotNull { it.queuedId }.toSet()
            return PendingTurns(messages.maxOfOrNull { it.id } ?: 0, delivered + queue.map { it.id }, delivered)
        }
    }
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
