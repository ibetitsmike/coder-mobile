package com.coder.agents.chats

internal fun ChatSummary.eligibleForAttention(userId: String) =
    !archived && parentId == null && canActAsOwner(userId)

internal fun attentionRows(chats: List<ChatSummary>, userId: String): List<ChatSummary> {
    val seen = mutableSetOf<String>()
    val needsYou = mutableListOf<ChatSummary>()
    val working = mutableListOf<ChatSummary>()
    val failed = mutableListOf<ChatSummary>()
    for (row in chats) {
        if (!row.eligibleForAttention(userId) || !seen.add(row.id)) continue
        when (row.shownStatus) {
            ChatStatus.RequiresAction -> needsYou.add(row)
            ChatStatus.Running, ChatStatus.Interrupting -> working.add(row)
            ChatStatus.Error -> failed.add(row)
            ChatStatus.Waiting, ChatStatus.Paused, is ChatStatus.Unknown -> Unit
        }
    }
    return needsYou + working + failed
}

/** Waits for the user, or ended with an error. */
internal val ChatSummary.waitsForUser get() = !archived &&
    (hasOpenQuestion || shownStatus == ChatStatus.RequiresAction || shownStatus == ChatStatus.Error)

/** A chat or subagent that waits for the user, and the chat of the list that it belongs to. */
internal data class WaitingChat(val root: String, val id: String, val unread: Boolean)

/** A search lists subagents as rows of their own. */
internal fun waitingChats(chats: List<ChatSummary>, userId: String): List<WaitingChat> =
    chats.filter { !it.archived && it.canActAsOwner(userId) }.flatMap { row ->
        (listOf(row) + row.children).filter { it.waitsForUser }.map { WaitingChat(row.parentId ?: row.id, it.id, it.unread) }
    }

/** When the user opened a chat or changed its read mark on this phone. */
internal data class ReadMark(val read: Boolean, val at: Long)

/** [rows] is what the chat list shows, which can be filtered but is newer than [snapshot]. */
internal fun chatsThatNeedUser(
    snapshot: AttentionSnapshot?, rows: List<ChatSummary>, userId: String, marks: Map<String, ReadMark>, visible: String?,
): Int {
    val shown = rows.flatMapTo(mutableSetOf()) { row -> row.children.map { it.id } + row.id }
    val hidden = snapshot?.run {
        waiting.filter { it.id !in shown }.map { chat ->
            val mark = marks[chat.id]?.takeIf { it.at >= updated }
            if (mark == null) chat else chat.copy(unread = !mark.read)
        }
    }.orEmpty()
    return (hidden + waitingChats(rows, userId)).filter { it.unread && visible != it.root && visible != it.id }
        .distinctBy { it.root }.size
}
