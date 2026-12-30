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
