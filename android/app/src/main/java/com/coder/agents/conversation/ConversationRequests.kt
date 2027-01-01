package com.coder.agents.conversation

import com.coder.agents.wire.validResourceId
import java.io.IOException
import okhttp3.HttpUrl
import org.json.JSONException
import org.json.JSONObject

internal class ConversationRequests(private val origin: HttpUrl, internal val chatId: String) {
    val chat: HttpUrl
    val preferences = origin.userPreferences

    init {
        require(validResourceId(chatId))
        chat = origin.resolve("/api/v2/chats")!!.newBuilder().addPathSegment(chatId).build()
    }

    fun file(id: String): HttpUrl {
        require(validResourceId(id))
        return origin.resolve("/api/v2/chats/files")!!.newBuilder().addPathSegment(id).build()
    }

    fun workspace(id: String): HttpUrl {
        require(validResourceId(id))
        return origin.resolve("/api/v2/workspaces")!!.newBuilder().addPathSegment(id).build()
    }

    fun stream(snapshotVersion: Long): HttpUrl {
        require(snapshotVersion > 0)
        return chat.newBuilder().addPathSegment("stream")
            .addQueryParameter("snapshot_version", snapshotVersion.toString()).build()
    }

    fun nestedCalls(messageId: Long, page: String? = null): HttpUrl {
        val builder = origin.resolve("/api/v2/chats/fork")!!.newBuilder()
            .addPathSegment(chatId).addPathSegment("nested-calls")
            .addQueryParameter("limit", "200")
        if (page != null) builder.addQueryParameter("page", page)
        else builder.addQueryParameter("min_message_id", messageId.toString())
            .addQueryParameter("before_message_id", (messageId + 1).toString())
        return builder.build()
    }

    fun watchNestedCalls(after: Long): HttpUrl = origin.resolve("/api/v2/chats/fork")!!.newBuilder()
        .addPathSegment(chatId).addPathSegment("nested-calls").addPathSegment("watch")
        .addQueryParameter("after", after.toString()).build()

    suspend fun page(beforeId: Long? = null, fetch: suspend (HttpUrl) -> String): JSONObject {
        val page = JSONObject(fetch(messages(beforeId, null, 50)))
        val rows = page.getJSONArray("messages")
        if (page.isNull("turn_start_id")) return page
        val start = page.getLong("turn_start_id")
        // The fill's has_more is scoped to one turn. Only the first page owns the history cursor.
        while (rows.length() in 1 until 1000) {
            val oldest = rows.getJSONObject(rows.length() - 1).getLong("id")
            if (oldest <= start) break
            val limit = minOf(200, 1000 - rows.length())
            try {
                val older = JSONObject(fetch(messages(oldest, start - 1, limit)))
                val extra = older.getJSONArray("messages")
                if (extra.length() == 0 || extra.getJSONObject(extra.length() - 1).getLong("id") >= oldest) break
                for (index in 0 until minOf(limit, extra.length())) rows.put(extra.getJSONObject(index))
                if (!older.optBoolean("has_more")) break
            } catch (_: IOException) {
                break
            } catch (_: JSONException) {
                break
            }
        }
        return page
    }

    fun attachments(before: Long): HttpUrl = chat.newBuilder().addPathSegment("attachments")
        .addQueryParameter("before_id", before.toString()).build()

    fun messages(before: Long?, after: Long?, limit: Int): HttpUrl {
        val builder = chat.newBuilder().addPathSegment("messages")
        if (before != null && before > 0) builder.addQueryParameter("before_id", before.toString())
        if (after != null && after > 0) builder.addQueryParameter("after_id", after.toString())
        return builder.addQueryParameter("limit", limit.toString()).build()
    }
}
