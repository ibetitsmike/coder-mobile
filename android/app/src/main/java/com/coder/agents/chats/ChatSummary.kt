package com.coder.agents.chats

import com.coder.agents.wire.jsDateOrNull
import com.coder.agents.wire.optional
import java.time.Instant
import java.time.OffsetDateTime
import org.json.JSONArray
import org.json.JSONObject

internal data class ChatSummary(
    val id: String,
    val title: String,
    val status: ChatStatus,
    val updatedAt: Instant,
    val unread: Boolean = false,
    val pinOrder: Int? = null,
    val projectId: String? = null,
    val lastTurn: String? = null,
    val error: String? = null,
    val titleUpdatedAt: Instant? = null,
    val diffs: List<ChatDiff> = emptyList(),
    val children: List<ChatSummary> = emptyList(),
    val ownerId: String? = null,
    val organizationId: String? = null,
    val parentId: String? = null,
    val workspaceId: String? = null,
    val archived: Boolean = false,
    val primary: ChatDiff? = null,
    val shared: Boolean = false,
    val summaryText: String? = null,
    val createdAt: Instant? = null,
    val rootChatId: String? = null,
    val automationId: String? = null,
    val waitsForAnswer: Boolean = false,
) {
    val hasOpenQuestion get() = status.working && waitsForAnswer
    val shownStatus: ChatStatus get() =
        if (waitsForAnswer && status == ChatStatus.Waiting && !archived) ChatStatus.RequiresAction else status
    val headBranch get() = primary?.headBranch
    val summary = when (status) {
        ChatStatus.Error -> error ?: lastTurn
        ChatStatus.Paused -> null
        else -> lastTurn
    }
    // A primary branch can differ from the sole PR that owns the line counts.
    private val sole = diffs.filter { it.state.isNotEmpty() }.singleOrNull()?.takeIf { it.url != null }
    val additions = sole?.additions ?: 0
    val deletions = sole?.deletions ?: 0
    val openPr = diffs.any { it.state == "open" }
    val mergedPr = !openPr && diffs.any { it.state == "merged" }
    // A chat's cost covers its whole tree (chatHelpers.ts getChatCostTreeID).
    val costTreeId = rootChatId ?: parentId ?: id
}

internal data class DiffRef(val origin: String, val branch: String)

internal data class ChatDiff(
    val ref: DiffRef,
    val state: String,
    val url: String?,
    val additions: Int,
    val deletions: Int,
    val number: Int? = null,
    val title: String? = null,
    val baseBranch: String? = null,
    val headBranch: String? = null,
    val files: Int = 0,
    val commits: Int? = null,
    val draft: Boolean = false,
    val changesRequested: Boolean = false,
    val approved: Boolean? = null,
)

internal data class ChatPage(val rows: List<ChatSummary>, val rawCount: Int)

internal fun decodeChatPage(body: String, search: Boolean = false, archived: Boolean = false): ChatPage {
    val rows = JSONArray(body)
    val chats = ArrayList<ChatSummary>(rows.length())
    val children = mutableMapOf<String, MutableList<ChatSummary>>()
    for (index in 0 until rows.length()) {
        val chat = rows.getJSONObject(index)
        // The archived view keeps the archived roots the active view skips.
        if (!search && chat.optBoolean("archived") != archived) continue
        val parent = chat.optional("parent_chat_id")
        if (!search && !parent.isNullOrEmpty()) {
            children.getOrPut(parent) { mutableListOf() }.add(chat.toChatSummary(includeChildren = false))
        } else {
            chats.add(chat.toChatSummary())
        }
    }
    return ChatPage(chats.map { row ->
        val extra = children[row.id] ?: return@map row
        row.copy(children = (row.children + extra).distinctBy { it.id })
    }, rows.length())
}

private fun chatTime(value: String): Instant? = OffsetDateTime.parse(value).toInstant().jsDateOrNull()

internal fun JSONObject.toChatSummary(includeChildren: Boolean = true): ChatSummary {
    val diffs = optJSONArray("diff_statuses")
    val children = if (includeChildren) optJSONArray("children") else null
    val id = getString("id")
    return ChatSummary(
        id = id,
        ownerId = optional("owner_id"),
        organizationId = optional("organization_id"),
        parentId = optional("parent_chat_id")?.ifEmpty { null },
        workspaceId = optional("workspace_id"),
        archived = optBoolean("archived"),
        shared = optBoolean("shared"),
        primary = optJSONObject("diff_status")?.toDiff(),
        title = getString("title"),
        status = ChatStatus.of(getString("status")),
        waitsForAnswer = optJSONObject("fork_activity")?.opt("waits_for_answer") == true,
        updatedAt = chatTime(getString("updated_at")) ?: Instant.EPOCH,
        unread = optBoolean("has_unread"),
        pinOrder = if (isNull("pin_order")) null else optInt("pin_order"),
        projectId = optional("project_id"),
        lastTurn = optional("last_turn_summary"),
        summaryText = optional("summary")?.ifBlank { null },
        createdAt = optional("created_at")?.let(::chatTime),
        rootChatId = optional("root_chat_id")?.ifEmpty { null },
        automationId = optional("automation_id")?.ifEmpty { null },
        error = optJSONObject("last_error")?.optional("message"),
        titleUpdatedAt = optional("title_updated_at")?.let(::chatTime),
        diffs = if (diffs == null) emptyList() else List(diffs.length()) { diffs.getJSONObject(it).toDiff() },
        children = if (children == null) emptyList() else (0 until children.length()).mapNotNull {
            val child = children.getJSONObject(it)
            if (child.optBoolean("archived")) null else child.toChatSummary(includeChildren = false).copy(parentId = id)
        }.distinctBy { it.id },
    )
}

internal fun JSONObject.toRef() = DiffRef(optional("remote_origin").orEmpty(), optional("git_branch").orEmpty())

internal fun JSONObject.toDiff() = ChatDiff(
    toRef(), optional("pull_request_state").orEmpty(), optional("url")?.ifEmpty { null },
    optInt("additions"), optInt("deletions"), optInt("pr_number").takeIf { it > 0 },
    optional("pull_request_title")?.ifBlank { null }, optional("base_branch")?.ifBlank { null },
    optional("head_branch")?.ifBlank { null }, optInt("changed_files"),
    if (isNull("commits")) null else optInt("commits"), optBoolean("pull_request_draft"),
    optBoolean("changes_requested"), if (isNull("approved")) null else optBoolean("approved"),
)
