package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal fun ConversationState.encodeCopy(chat: JSONObject, limit: Int): JSONObject? {
    val rows = messages.mapNotNull { message -> message.server?.json?.let { message to it } }
    if (rows.isEmpty()) return null

    val sizes = rows.map { (_, json) -> json.toString().toByteArray(Charsets.UTF_8).size.toLong() }
    var bytes = 0L
    var index = rows.lastIndex
    while (index >= 0 && bytes + sizes[index] <= limit.toLong()) {
        bytes += sizes[index]
        index--
    }
    index++
    if (index == rows.size) return null

    var retainedStart = turnStartId
    var retainedHasMore = hasMore
    if (index > 0) {
        retainedHasMore = true
        val nextTurn = (index until rows.size).firstOrNull { rows[it].first.startsTurn }
        if (nextTurn != null) {
            index = nextTurn
            retainedStart = rows[index].first.id
        } else {
            retainedStart = rows.take(index).lastOrNull { it.first.startsTurn }?.first?.id ?: turnStartId
        }
    }

    val array = JSONArray()
    for ((_, json) in rows.subList(index, rows.size).sortedByDescending { it.first.id }) array.put(json)
    val queued = JSONArray()
    for (row in queue) row.server?.json?.let { queued.put(it) }
    return JSONObject()
        .put("messages", array)
        .put("queued_messages", queued)
        .put("has_more", retainedHasMore)
        .put("turn_start_id", retainedStart ?: JSONObject.NULL)
        .put("snapshot_version", version)
        .put("chat", chat)
}
