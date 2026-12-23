package com.coder.agents.conversation

import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.nilUuid
import com.coder.agents.wire.validResourceId
import okhttp3.Request
import org.json.JSONObject

internal data class WorkspaceChange(val from: String?, val target: ChatWorkspace?) : Submission

internal fun ConversationRequests.workspaceChange(change: WorkspaceChange): Request {
    val id = change.target?.id ?: nilUuid
    return Request.Builder().url(chat).patch(JSONObject().put("workspace_id", id).jsonBody()).build()
}

internal val ConversationView.canBindWorkspace get() = owned && history != null &&
    validResourceId(record?.settings?.organization.orEmpty()) && composer.pending == null && composer.connected &&
    composer.editing == null && composer.draft.files.none { it.uploading }

internal fun ConversationView.accepts(change: WorkspaceChange): Boolean {
    if (!canBindWorkspace || change.from != record?.workspaceId) return false
    val target = change.target ?: return change.from != null
    return validResourceId(target.id) && target.id != nilUuid && target.id != change.from &&
        target.organization == record?.settings?.organization
}

internal fun ConversationView.workspaceChoices(): List<ChatWorkspace> {
    val rows = workspaces.orEmpty()
    val id = record?.workspaceId ?: return rows
    if (rows.any { it.id == id }) return rows
    return listOf(ChatWorkspace(id, workspaceName ?: id, record.settings?.organization.orEmpty())) + rows
}

internal fun ComposerDraft.forWorkspace(id: String?): ComposerDraft {
    if (parked.isEmpty() && files.none { it.result is UploadedFile.Workspace }) return this
    val (active, inactive) = (files + parked).partition {
        it.result !is UploadedFile.Workspace || it.result.workspace == id
    }
    return copy(files = active, parked = inactive)
}

internal fun ConversationView.withWorkspace(next: ChatRecord, workspace: BoundWorkspace?): ConversationView =
    copy(record = next, workspace = workspace,
        workspaceFailed = workspaceFailed && record?.workspaceId == next.workspaceId,
        parentTitle = parentTitle.takeIf { record?.summary?.parentId == next.summary?.parentId },
        composer = composer.copy(draft = if (composer.editing == null) composer.draft.forWorkspace(next.workspaceId) else composer.draft,
            editing = composer.editing?.let { it.copy(previous = it.previous.forWorkspace(next.workspaceId)) }))
