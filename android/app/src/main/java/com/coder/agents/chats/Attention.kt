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

/** Waits for the user, or ended with an error, and the user has not seen it yet. */
internal val ChatSummary.needsUser get() = unread && !archived &&
    (hasOpenQuestion || shownStatus == ChatStatus.RequiresAction || shownStatus == ChatStatus.Error)

/** [rows] is what the chat list shows, which can be filtered but is newer than [snapshot]. */
internal fun chatsThatNeedUser(snapshot: AttentionSnapshot?, rows: List<ChatSummary>, seen: Map<String, Long>, visible: String?): Int {
    val shown = rows.associateBy { it.id }
    val hidden = snapshot?.let { current ->
        current.unseen.orEmpty().count { id ->
            id !in shown && id != visible && (seen[id] ?: 0L) < current.updated
        }
    } ?: 0
    return hidden + rows.count { row -> row.id != visible && (listOf(row) + row.children).any { it.id != visible && it.needsUser } }
}
