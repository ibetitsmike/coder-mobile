package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal fun ConversationState.encodeCopy(chat: JSONObject, limit: Int): JSONObject? {
    val rows = messages.mapNotNull { message -> message.server?.json?.let { message to it } }
    if (rows.isEmpty()) return null

    val calls = rows.map { (message, _) -> nested[message.id].orEmpty().mapNotNull { it.server?.json } }
    val sizes = rows.indices.map { row -> (calls[row] + rows[row].second).sumOf { it.utf8Size() } }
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
    val kept = calls.subList(index, rows.size).flatten()
    return JSONObject()
        .put("messages", array)
        .put("queued_messages", queued)
        .put("has_more", retainedHasMore)
        .put("turn_start_id", retainedStart ?: JSONObject.NULL)
        .put("snapshot_version", version)
        .put("chat", chat)
        .apply { if (kept.isNotEmpty()) put("nested_calls", JSONArray(kept)) }
}

private fun JSONObject.utf8Size() = toString().toByteArray(Charsets.UTF_8).size.toLong()

internal fun decodeCopy(chatId: String, page: JSONObject): ConversationState {
    val calls = decodeNestedCalls(chatId, page.optJSONArray("nested_calls")).groupBy { it.messageId }
    return calls.entries.fold(ConversationState.seed(chatId, page)) { state, (messageId, saved) ->
        state.withNested(NestedRead(messageId, saved.map { it.bashId }.toSet()), saved)
    }
}
