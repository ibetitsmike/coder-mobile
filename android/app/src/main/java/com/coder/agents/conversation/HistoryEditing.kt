package com.coder.agents.conversation

internal data class EditMessage(val id: Long, val input: TurnInput) : Submission

internal enum class EditKind { Queue, History }

internal data class ComposerEdit(
    val kind: EditKind,
    val id: Long,
    val original: ComposerDraft,
    val previous: ComposerDraft,
    val changedModel: Boolean = false,
    val changedEffort: Boolean = false,
) {
    val queueId get() = id.takeIf { kind == EditKind.Queue }
    val historyId get() = id.takeIf { kind == EditKind.History }
}

internal fun Composer.beginEdit(kind: EditKind, id: Long, source: ComposerDraft): Composer {
    val content = source.copy(model = draft.model, effort = draft.effort)
    return copy(draft = content, editing = ComposerEdit(kind, id, content, editing?.previous ?: draft), error = null)
}

internal fun ConversationView.historyTarget(id: Long): ChatMessage? {
    val state = history ?: return null
    if (id <= 0 || id.isPendingId() || state.pending.editedId != null) return null
    val row = state.messages.getOrNull(state.messages.binarySearchBy(id) { it.id }) ?: return null
    return row.takeIf { it.role == "user" && it.draft != null }
}

internal fun ConversationView.historyDraft(id: Long): ComposerDraft? {
    if (!editable || composer.pending != null || composer.draft.files.any { it.uploading }) return null
    val editing = composer.editing?.historyId
    if (editing != null && id >= editing) return null
    return historyTarget(id)?.draft?.forWorkspace(record?.workspaceId)?.takeUnless { it.empty }
}

internal fun ConversationView.beginHistory(id: Long): ConversationView {
    val draft = historyDraft(id) ?: return this
    return copy(composer = composer.beginEdit(EditKind.History, id, draft))
}

internal fun ConversationView.cancelHistory(): ConversationView {
    val edit = composer.editing ?: return this
    if (edit.historyId == null || composer.pending != null) return this
    val marked = history?.shownQueue?.firstOrNull { it.editing && it.draft != null }
    val restored = if (marked != null) composer.beginEdit(EditKind.Queue, marked.id, requireNotNull(marked.draft))
        else composer.copy(draft = edit.previous, editing = null, error = null)
    return copy(composer = restored)
}
