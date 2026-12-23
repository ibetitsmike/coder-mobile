package com.coder.agents.chats

import com.coder.agents.conversation.validResourceId
import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okio.ByteString.Companion.encodeUtf8

private const val attentionFilter = "status:requires_action,running,interrupting,error"

internal suspend fun loadAttention(origin: HttpUrl, userId: String, get: suspend (HttpUrl) -> String): List<ChatSummary> {
    val rows = linkedMapOf<String, ChatSummary>()
    var offset = 0
    while (true) {
        val page = decodeChatPage(get(origin.ownedChats(offset, attentionFilter).build()))
        val previous = rows.size
        for (row in page.rows) rows.putIfAbsent(row.id, row)
        if (page.rawCount < pageLimit) break
        if (rows.size == previous) throw IOException()
        offset += page.rawCount
    }
    return attentionRows(rows.values.toList(), userId)
}

internal data class AttentionItem(val id: String, val title: String, val status: ChatStatus, val updated: Long, val route: String)

internal data class AttentionSnapshot(
    val account: String,
    val host: String,
    val updated: Long,
    val needsYou: Int,
    val items: List<AttentionItem>,
) {
    fun isFresh(now: Long) = now - updated in 0 until TimeUnit.MINUTES.toMillis(30)

    fun resolve(scope: String, route: String): String? = if (scope != account) null else
        items.firstOrNull { it.route == route }?.id?.takeIf(::validResourceId)

    companion object {
        fun create(scope: String, host: String, rows: List<ChatSummary>): AttentionSnapshot {
            val items = rows.take(3).map { row ->
                val route = "$scope\u0000${row.id}".encodeUtf8().sha256().hex()
                AttentionItem(row.id, row.title, row.status, row.updatedAt.toEpochMilli(), route)
            }
            return AttentionSnapshot(scope, host, System.currentTimeMillis(), rows.count { it.status == ChatStatus.RequiresAction }, items)
        }
    }
}
