package com.coder.agents.chats

import com.coder.agents.auth.Account
import com.coder.agents.wire.validResourceId
import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okio.ByteString.Companion.encodeUtf8

private const val attentionFilter = "status:requires_action,running,interrupting,error"
private const val attentionPages = 20

internal suspend fun loadAttention(origin: HttpUrl, userId: String, get: suspend (HttpUrl) -> String): List<ChatSummary> =
    attentionRows(loadOpenChats(origin, get), userId)

internal suspend fun loadAttentionSnapshot(account: Account, get: suspend (HttpUrl) -> String): AttentionSnapshot {
    val asked = System.currentTimeMillis()
    val chats = loadOpenChats(account.origin, get)
    return AttentionSnapshot.create(account.preferenceKey, account.host, attentionRows(chats, account.id), asked,
        waitingChats(chats, account.id))
}

/** Every chat that works, waits or failed, and the newest idle ones, which can have a question or a subagent that waits. */
private suspend fun loadOpenChats(origin: HttpUrl, get: suspend (HttpUrl) -> String): List<ChatSummary> {
    val rows = linkedMapOf<String, ChatSummary>()
    var offset = 0
    var pages = 0
    while (pages < attentionPages) {
        val page = decodeChatPage(get(origin.ownedChats(offset, attentionFilter).build()))
        pages++
        val previous = rows.size
        for (row in page.rows) rows.putIfAbsent(row.id, row)
        if (page.rawCount < pageLimit) break
        if (rows.size == previous) throw IOException()
        offset += page.rawCount
    }
    try {
        val page = decodeChatPage(get(origin.ownedChats(0, "status:waiting").build()))
        for (row in page.rows) rows.putIfAbsent(row.id, row)
    } catch (_: IOException) {
    }
    return rows.values.toList()
}

internal data class AttentionItem(val id: String, val title: String, val status: ChatStatus, val updated: Long, val route: String)

internal data class AttentionSnapshot(
    val account: String,
    val host: String,
    val updated: Long,
    val needsYou: Int,
    val items: List<AttentionItem>,
    /** For the bar in the app. */
    val waiting: List<WaitingChat> = emptyList(),
) {
    fun isFresh(now: Long) = now - updated in 0 until TimeUnit.MINUTES.toMillis(30)

    fun resolve(scope: String, route: String): String? = if (scope != account) null else
        items.firstOrNull { it.route == route }?.id?.takeIf(::validResourceId)

    companion object {
        fun create(scope: String, host: String, rows: List<ChatSummary>, asked: Long = System.currentTimeMillis(),
            waiting: List<WaitingChat> = emptyList()): AttentionSnapshot {
            val items = rows.take(3).map { row ->
                val route = "$scope\u0000${row.id}".encodeUtf8().sha256().hex()
                AttentionItem(row.id, row.title, row.shownStatus, row.updatedAt.toEpochMilli(), route)
            }
            return AttentionSnapshot(scope, host, asked, rows.count { it.shownStatus == ChatStatus.RequiresAction }, items, waiting)
        }
    }
}
