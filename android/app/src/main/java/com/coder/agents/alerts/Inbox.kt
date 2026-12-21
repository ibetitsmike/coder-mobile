package com.coder.agents.alerts

import com.coder.agents.chats.webLink
import com.coder.agents.conversation.jsonBody
import com.coder.agents.conversation.validResourceId
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

internal data class InboxAction(val label: String, val url: HttpUrl)
internal data class InboxItem(val id: String, val content: String, val created: Instant, val unread: Boolean,
    val actions: List<InboxAction>)

internal data class Inbox(val items: List<InboxItem>, val unread: Int, val more: Boolean) {
    fun append(page: Inbox) = Inbox((items + page.items).distinctBy { it.id }, page.unread,
        page.more && page.items.lastOrNull()?.id != items.lastOrNull()?.id)

    fun receive(update: InboxUpdate) = copy(unread = update.unread,
        items = listOf(update.item) + items.filterNot { it.id == update.item.id })

    fun marked(update: InboxUpdate) = copy(unread = update.unread,
        items = items.map { if (it.id == update.item.id) update.item else it })

    fun markedAll() = copy(unread = 0, items = items.map { it.copy(unread = false) })
}

internal data class InboxUpdate(val item: InboxItem, val unread: Int)

internal class InboxRequests(private val origin: HttpUrl) {
    private val inbox = origin.resolve("/api/v2/notifications/inbox")!!
    val watch = inbox.newBuilder().addPathSegment("watch").addQueryParameter("read_status", "unread").build()
    fun list(before: String? = null) = if (before == null) inbox else
        inbox.newBuilder().addQueryParameter("starting_before", before).build()

    fun mark(id: String): Request {
        require(validResourceId(id))
        return Request.Builder().url(inbox.newBuilder().addPathSegment(id).addPathSegment("read-status").build())
            .put(JSONObject().put("is_read", true).jsonBody()).build()
    }

    fun markAll() = Request.Builder().url(inbox.newBuilder().addPathSegment("mark-all-as-read").build())
        .put("".toRequestBody()).build()

    fun page(body: String): Inbox {
        val data = JSONObject(body)
        val rows = data.optJSONArray("notifications") ?: JSONArray()
        return Inbox(List(rows.length()) { item(rows.getJSONObject(it)) }.distinctBy { it.id },
            data.getInt("unread_count"), rows.length() == 25)
    }

    fun update(body: String): InboxUpdate {
        val data = JSONObject(body)
        return InboxUpdate(item(data.getJSONObject("notification")), data.getInt("unread_count"))
    }

    private fun item(row: JSONObject): InboxItem {
        val actions = row.optJSONArray("actions") ?: JSONArray()
        return InboxItem(row.getString("id").also { require(validResourceId(it)) }, row.getString("content"),
            Instant.parse(row.getString("created_at")), row.isNull("read_at"),
            (0 until actions.length()).mapNotNull { index ->
                val action = actions.optJSONObject(index) ?: return@mapNotNull null
                val label = action.optString("label").takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val path = action.optString("url").takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val url = if (path.startsWith('/') && !path.startsWith("//") && '\\' !in path) origin.resolve(path)
                    else path.webLink()
                url?.let { InboxAction(label, it) }
            })
    }
}
