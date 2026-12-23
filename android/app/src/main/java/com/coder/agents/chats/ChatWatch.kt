package com.coder.agents.chats

import com.coder.agents.wire.optional
import org.json.JSONObject

internal data class ChatWatch(
    val kind: String,
    val chat: ChatSummary,
    val changed: ChatDiff?,
    val removed: DiffRef?,
    val model: String?,
    val buildId: String? = null,
    val agentId: String? = null,
) {
    val parentId = chat.parentId

    // shouldInvalidateProjectSummaries (AgentsPageLayout.tsx:131-148): the
    // summaries count top-level chats by status and project.
    val changesProjectSummaries: Boolean
        get() = parentId == null && when (kind) {
            "project_change" -> true
            "action_required", "created", "deleted", "status_change" -> chat.projectId != null
            else -> false
        }

    fun applyTo(rows: List<ChatSummary>, allowInsert: Boolean = true, activeChat: String? = null): List<ChatSummary> {
        if (parentId == null) return patch(rows, allowInsert, activeChat)
        return rows.map { parent ->
            if (parent.id != parentId) parent else parent.copy(children = patch(parent.children, true, activeChat))
        }
    }

    private fun patch(rows: List<ChatSummary>, allowInsert: Boolean, activeChat: String?): List<ChatSummary> = when (kind) {
        "deleted" -> rows.filterNot { it.id == chat.id }
        "created" -> if (allowInsert && !chat.archived && rows.none { it.id == chat.id }) listOf(chat) + rows else rows
        else -> rows.map { if (it.id == chat.id) merge(it, activeChat) else it }
    }

    fun merge(old: ChatSummary, activeChat: String?): ChatSummary {
        if (kind == "title_change") {
            if (old.titleUpdatedAt != null && chat.titleUpdatedAt != null && chat.titleUpdatedAt <= old.titleUpdatedAt) return old
            return old.copy(title = chat.title, titleUpdatedAt = chat.titleUpdatedAt)
        }
        val fresh = chat.updatedAt >= old.updatedAt
        val statusChange = kind == "status_change" && fresh
        val diffChange = kind == "diff_status_change"
        val diffs = if (diffChange) mergeDiffs(old.diffs) else old.diffs
        return old.copy(
            status = if (statusChange) chat.status else old.status,
            error = if (statusChange) chat.error else old.error,
            updatedAt = maxOf(old.updatedAt, chat.updatedAt),
            unread = old.unread || (statusChange && chat.id != activeChat),
            lastTurn = if (kind == "summary_change") chat.lastTurn else old.lastTurn,
            projectId = if (kind == "project_change") chat.projectId else old.projectId,
            workspaceId = if (fresh) chat.workspaceId else old.workspaceId,
            primary = if (diffChange) diffs.find { it.ref == chat.primary?.ref } else old.primary,
            diffs = diffs,
        )
    }

    private fun mergeDiffs(old: List<ChatDiff>): List<ChatDiff> {
        val refs = old.associateByTo(linkedMapOf()) { it.ref }
        if (changed != null) refs[changed.ref] = changed
        chat.primary?.let { refs.putIfAbsent(it.ref, it) }
        if (removed != null) refs.remove(removed)
        return refs.values.toList()
    }
}

internal fun decodeWatch(text: String): ChatWatch? = try {
    val event = JSONObject(text)
    val chat = event.getJSONObject("chat")
    val diff = event.optJSONObject("changed_diff_status")
    val status = diff?.optJSONObject("status")
    val change = status?.toDiff()
    val tombstone = change != null && change.ref == DiffRef("", "") && change.state.isEmpty() && change.url == null &&
        status.optInt("pr_number") == 0 && status.optional("pull_request_title").isNullOrEmpty()
    ChatWatch(
        event.getString("kind"), chat.toChatSummary(), change.takeUnless { tombstone },
        if (tombstone) diff.getJSONObject("ref").toRef() else null, chat.optional("last_model_config_id"),
        chat.optional("build_id"), chat.optional("agent_id"),
    )
} catch (_: org.json.JSONException) {
    null
} catch (_: java.time.format.DateTimeParseException) {
    null
}
