package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus

internal enum class QueuePermission { Checking, Allowed, Denied, Failed }

internal val ConversationView.canChangeQueue get() = owned && composer.connected && composer.pending == null
internal val ConversationView.canManageQueue get() = canChangeQueue && composer.permission == QueuePermission.Allowed
internal val ConversationView.promoteHead get() = history?.shownQueue?.firstOrNull()?.takeIf {
    editable && canManageQueue && composer.editing == null && composer.draft.empty &&
        it.behavior == "queue" && !it.editing && !it.id.isPendingId()
}

internal fun ConversationView.accepts(change: QueueChange): Boolean {
    if (!canChangeQueue || change.id <= 0 || change.id.isPendingId()) return false
    val rows = history?.shownQueue ?: return false
    val row = rows.find { it.id == change.id } ?: return false
    return when (change) {
        is QueueChange.Delete -> canManageQueue
        is QueueChange.Promote -> canManageQueue && row.behavior == "queue"
        is QueueChange.Edit -> when {
            change.editing -> editable && composer.draft.files.none { it.uploading } && row.draft != null && (status != ChatStatus.Paused || row.editing || rows.none { it.editing })
            change.input == null -> row.editing
            else -> canSend && composer.editing?.queueId == row.id && row.editing && row.draft != null
        }
    }
}

internal fun ConversationView.sendAction(): Submission? {
    promoteHead?.let { return QueueChange.Promote(it.id) }
    if (!canSend) return null
    val edit = composer.editing
    if (edit == null) {
        val command = commandCandidate ?: return Submission.Send
        val menu = skillMenu ?: return null
        if (menu.failed.isNotEmpty()) return null
        return if (command in menu.commands) command else Submission.Send
    }
    fun input(model: String?) = TurnInput(composer.draft.text, model, effort.takeIf { edit.changedEffort },
        composer.draft.uploaded, composer.draft.skills, composer.draft.comments)
    val picked = selectedModel?.id
    if (edit.kind == EditKind.History) {
        val row = historyTarget(edit.id) ?: return null
        val original = modelId(row.model)
        return EditMessage(row.id, input(picked.takeIf { original != null && it != original }))
    }
    val row = history?.shownQueue?.find { it.id == edit.id } ?: return null
    val replaceModel = edit.changedModel || composer.catalog?.unavailable(row.model) == true
    return QueueChange.Edit(row.id, false, input(picked.takeIf { replaceModel }))
}

private fun Composer.beginEdit(row: QueuedMessage) = beginEdit(EditKind.Queue, row.id, requireNotNull(row.draft))

internal fun ConversationView.followQueue(): ConversationView {
    if (!owned || composer.pending != null) return this
    val marked = history?.shownQueue?.firstOrNull { it.editing && it.draft != null }
    val editing = composer.editing
    if (editing?.historyId != null) {
        if (historyTarget(editing.id) != null) return this
        if (editing.original == composer.draft) return cancelHistory()
        return copy(composer = composer.copy(editing = null, error = null))
    }
    if (marked?.id == editing?.queueId) return this
    val next = when {
        editing != null && editing.original != composer.draft -> composer.copy(editing = null)
        editing == null && !composer.draft.empty -> composer
        marked != null -> composer.beginEdit(marked)
        editing != null -> composer.copy(draft = editing.previous, editing = null)
        else -> composer
    }
    return copy(composer = next)
}

internal fun ConversationView.beginQueue(change: QueueChange): ConversationView {
    val current = requireNotNull(history)
    val next = current.pending.change(change, current.queue, composer.draft.files)
    val editor = when {
        change is QueueChange.Edit && change.editing -> composer.beginEdit(current.shownQueue.first { it.id == change.id })
        composer.editing?.queueId == change.id -> composer.copy(draft = composer.editing.previous, editing = null)
        else -> composer
    }
    return copy(history = current.copy(pending = next), composer = editor)
}

internal fun ConversationView.failQueue(change: QueueChange, before: ConversationView, missing: Boolean): ConversationView {
    val current = requireNotNull(history)
    val rolledBack = current.copy(pending = current.pending.failed(requireNotNull(before.history).pending.nextId))
    val editor = when {
        change !is QueueChange.Edit -> composer
        change.editing -> composer.copy(draft = before.composer.draft, editing = before.composer.editing)
        change.input != null && missing -> composer.copy(draft = before.composer.draft, editing = null)
        change.input != null -> composer.copy(draft = before.composer.draft,
            editing = before.composer.editing?.copy(previous = composer.draft))
        else -> composer
    }
    return copy(history = rolledBack, composer = editor)
}
