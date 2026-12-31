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
private val ChatSummary.waitsForUser get() = !archived &&
    (hasOpenQuestion || shownStatus == ChatStatus.RequiresAction || shownStatus == ChatStatus.Error)

/** The user has not seen yet that it waits. */
internal val ChatSummary.needsUser get() = unread && waitsForUser

/** A chat or subagent that waits for the user, and the chat of the list that it belongs to. */
internal data class WaitingChat(val root: String, val id: String, val unread: Boolean)

internal fun waitingChats(chats: List<ChatSummary>, userId: String): List<WaitingChat> =
    chats.filter { it.eligibleForAttention(userId) }.flatMap { root ->
        (listOf(root) + root.children).filter { it.waitsForUser }.map { WaitingChat(root.id, it.id, it.unread) }
    }

/** When the user opened a chat or changed its read mark on this phone. */
internal data class ReadMark(val read: Boolean, val at: Long)

/** [rows] is what the chat list shows, which can be filtered but is newer than [snapshot]. */
internal fun chatsThatNeedUser(snapshot: AttentionSnapshot?, rows: List<ChatSummary>, marks: Map<String, ReadMark>, visible: String?): Int {
    val shown = rows.mapTo(mutableSetOf()) { it.id }
    val hidden = snapshot?.let { current ->
        current.waiting.filter { chat ->
            val mark = marks[chat.id]?.takeIf { it.at >= current.updated }
            chat.root !in shown && visible != chat.root && visible != chat.id && if (mark != null) !mark.read else chat.unread
        }.distinctBy { it.root }.size
    } ?: 0
    return hidden + rows.count { row -> row.id != visible && (listOf(row) + row.children).any { it.id != visible && it.needsUser } }
}
