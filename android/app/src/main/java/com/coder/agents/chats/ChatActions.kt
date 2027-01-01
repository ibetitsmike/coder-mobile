package com.coder.agents.chats

import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.archive
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.nilUuid
import com.coder.agents.wire.validResourceId
import com.coder.agents.wire.webLink
import com.coder.agents.workspaces.Workspace
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

internal enum class ChatAction {
    Pin, Unpin, MoveUp, MoveDown, MarkRead, MarkUnread, Rename, Move, Share,
    ShowSubagents, HideSubagents, OpenWindow, ViewPullRequest, CopyId, CopyBranch, Archive, ArchiveAndDelete, Unarchive
}

internal enum class FamilyBlock { Active, Paused }

internal val ChatSummary.block: FamilyBlock? get() = when {
    status.active || children.any { it.status.active } -> FamilyBlock.Active
    status == ChatStatus.Paused || children.any { it.status == ChatStatus.Paused } -> FamilyBlock.Paused
    else -> null
}

internal fun ChatSummary.canActAsOwner(userId: String) =
    userId.isNotBlank() && ownerId == userId && validResourceId(id)

// canShare is the chat's `share` authorization, asked when the menu opens
// (ChatTopBar.tsx:133-147). While it is unknown the row stays hidden.
internal fun ChatSummary.actions(
    userId: String,
    current: Boolean,
    subagentsExpanded: Boolean? = null,
    listRow: Boolean = true,
    canShare: Boolean? = null,
    windows: Boolean = false,
): List<ChatAction> = buildList {
    val owned = canActAsOwner(userId)
    val root = parentId == null
    if (owned) {
        if (!archived && root) add(if ((pinOrder ?: 0) > 0) ChatAction.Unpin else ChatAction.Pin)
        if (listRow && !current) add(if (unread) ChatAction.MarkRead else ChatAction.MarkUnread)
        if (!archived) {
            add(ChatAction.Rename)
            if (root) add(ChatAction.Move)
        }
        // iOS keeps Share for archived root chats too (ChatMenu showsShare).
        if (root && canShare == true) add(ChatAction.Share)
    }
    if (listRow && root && children.isNotEmpty() && subagentsExpanded != null) {
        add(if (subagentsExpanded) ChatAction.HideSubagents else ChatAction.ShowSubagents)
    }
    if (listRow && windows && validResourceId(id)) add(ChatAction.OpenWindow)
    if (diffs.any { it.pullRequest != null }) add(ChatAction.ViewPullRequest)
    add(ChatAction.CopyId)
    if (headBranch != null) add(ChatAction.CopyBranch)
    if (owned && root) add(if (archived) ChatAction.Unarchive else ChatAction.Archive)
    if (owned && root && !archived && workspaceId != null) add(ChatAction.ArchiveAndDelete)
}

private val localActions = setOf(ChatAction.ShowSubagents, ChatAction.HideSubagents, ChatAction.OpenWindow,
    ChatAction.ViewPullRequest, ChatAction.CopyId, ChatAction.CopyBranch)

internal fun ChatSummary.enabled(action: ChatAction, online: Boolean = true) =
    if (!online) action in localActions else when (action) {
    ChatAction.Archive, ChatAction.ArchiveAndDelete -> block == null
    ChatAction.Move -> block != FamilyBlock.Active
    else -> true
}

internal fun ChatSummary.projectChoices(projects: List<ChatProject>) = projects.filter {
    !organizationId.isNullOrBlank() && it.organization == organizationId && validResourceId(it.id) && it.id != nilUuid
}

internal val ChatDiff.pullRequest: HttpUrl? get() {
    if (state.isEmpty()) return null
    return url?.webLink()
}

private val repoRoutes = setOf("tree", "blob", "compare", "commit", "commits", "branches", "releases", "tags", "wiki")

internal val ChatDiff.pullNumber: String? get() = number?.toString() ?: pullRequest?.pullPath()?.last()

// The owner and repository in the pull request's URL.
internal val ChatDiff.pullRepository: String? get() = url?.webLink()?.pullPath()?.let { "${it[0]}/${it[1]}" }

// The owner, repository, "pull" and number of a URL such as /coder/coder/pull/12/files.
private fun HttpUrl.pullPath(): List<String>? {
    val segments = encodedPathSegments.filter(String::isNotEmpty)
    for ((index, segment) in segments.withIndex()) {
        if (segment in repoRoutes) return null
        if (segment == "pull" && index >= 2) {
            val next = segments.getOrNull(index + 1) ?: return null
            if (next.all { it in '0'..'9' }) return segments.subList(index - 2, index + 2)
        }
    }
    return null
}

internal const val maxChatTitle = 200

// Where Move up and Move down send a pinned chat, as 1-based pin_order values
// (ChatsPanel.tsx handleDragEnd). Each is null at its end of the list.
internal data class PinMoves(val up: Int?, val down: Int?) {
    companion object {
        val none = PinMoves(null, null)

        fun pinned(index: Int, count: Int): PinMoves {
            if (index < 0 || index >= count) return none
            return PinMoves(index.takeIf { it > 0 }, (index + 2).takeIf { it <= count })
        }
    }
}

// getOwnPinnedChats (site/src/pages/AgentsPage/utils/pinnedChats.ts): the
// owner's pins in pin order.
internal fun List<ChatSummary>.ownPins(userId: String): List<ChatSummary> =
    filter { (it.pinOrder ?: 0) > 0 && it.canActAsOwner(userId) }.sortedBy { it.pinOrder }

internal fun List<ChatSummary>.pinMoves(id: String, userId: String): PinMoves {
    val pins = ownPins(userId)
    return PinMoves.pinned(pins.indexOfFirst { it.id == id }, pins.size)
}

internal sealed interface ChatEdit {
    data class Pin(val pinned: Boolean) : ChatEdit
    data class Read(val read: Boolean) : ChatEdit
    /** [offer] is the project that the user can pin afterwards. */
    data class Move(val projectId: String?, val offer: ChatProject? = null) : ChatEdit
    data class Reorder(val position: Int) : ChatEdit
    data class Rename(val title: String) : ChatEdit
    data class Archive(val archived: Boolean) : ChatEdit
    /** The archive comes first, because the server refuses it for a chat that works. */
    data class ArchiveAndDelete(val workspace: Workspace?) : ChatEdit
}

internal fun ConversationRequests.change(edit: ChatEdit): Request {
    val field = when (edit) {
        is ChatEdit.Pin -> JSONObject().put("pin_order", if (edit.pinned) 1 else 0)
        is ChatEdit.Reorder -> JSONObject().put("pin_order", edit.position)
        is ChatEdit.Read -> JSONObject().put("read", edit.read)
        is ChatEdit.Move -> {
            require(edit.projectId == null || validResourceId(edit.projectId) && edit.projectId != nilUuid)
            JSONObject().put("project_id", edit.projectId ?: nilUuid)
        }
        is ChatEdit.Rename -> {
            val title = edit.title.trim()
            require(title.isNotEmpty() && title.codePointCount(0, title.length) <= maxChatTitle)
            JSONObject().put("title", title)
        }
        is ChatEdit.Archive -> return archive(edit.archived)
        is ChatEdit.ArchiveAndDelete -> return archive(true)
    }
    return Request.Builder().url(chat).patch(field.jsonBody()).build()
}

internal fun ConversationRequests.proposeTitle(): Request = Request.Builder()
    .url(chat.newBuilder().addPathSegments("title/propose").build()).post(ByteArray(0).toRequestBody()).build()
