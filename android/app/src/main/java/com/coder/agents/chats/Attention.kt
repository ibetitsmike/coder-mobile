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
        when (row.status) {
            "requires_action" -> needsYou.add(row)
            "running", "interrupting" -> working.add(row)
            "error" -> failed.add(row)
        }
    }
    return needsYou + working + failed
}
