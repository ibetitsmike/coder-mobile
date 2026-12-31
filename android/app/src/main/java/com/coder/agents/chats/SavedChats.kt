package com.coder.agents.chats

import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.saveDue
import com.coder.agents.wire.optional
import java.time.Instant
import java.time.format.DateTimeParseException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** The saved chat list: [kept] are the chats that can open without a connection. */
internal class SavedChatList(val rows: List<ChatSummary>, val kept: Set<String>, val confirmedAt: Instant)

/**
 * The chat list on the phone: the first page of the active chats, and every chat with a copy,
 * because an older one is not on that page.
 */
internal class SavedChats(
    private val copies: SavedCopies, private val clock: () -> Long = { System.currentTimeMillis() },
) {
    private val lock = Mutex()
    private var savedAt = 0L

    suspend fun savePage(body: String) = lock.withLock {
        if (!saveDue(savedAt, clock())) return@withLock
        if (copies.write(pageName, body.toByteArray(Charsets.UTF_8))) savedAt = clock()
    }

    suspend fun opened(chat: JSONObject) {
        lock.withLock {
            val old = read(openedName)?.array ?: JSONArray()
            val copied = kept(ids(old))
            val current = JSONObject(chat.toString())
            current.remove("children")
            val array = JSONArray().put(current)
            val id = chat.getString("id")
            for (index in 0 until old.length()) {
                val entry = old.getJSONObject(index)
                val oldId = entry.getString("id")
                if (oldId != id && oldId in copied) array.put(entry)
            }
            copies.write(openedName, array.toString().toByteArray(Charsets.UTF_8))
        }
    }

    suspend fun load(): SavedChatList? = lock.withLock {
        val page = read(pageName)
        val opened = read(openedName)
        if (page == null && opened == null) return@withLock null
        val pageIds = page?.let { ids(it.array) } ?: emptySet()
        val openedIds = opened?.let { ids(it.array) } ?: emptySet()
        val available = kept(pageIds + openedIds)
        val combined = page?.array ?: JSONArray()
        val added = mutableListOf<JSONObject>()
        opened?.array?.let { array ->
            for (index in 0 until array.length()) {
                val chat = array.getJSONObject(index)
                val id = chat.getString("id")
                if (!chat.optBoolean("archived") && id in available && id !in pageIds) {
                    combined.put(chat)
                    added += chat
                }
            }
        }
        val combinedIds = (0 until combined.length()).mapNotNull { index ->
            val chat = combined.getJSONObject(index)
            chat.getString("id").takeIf { chat.optional("parent_chat_id").isNullOrEmpty() }
        }.toSet()
        added.forEach { chat ->
            val parent = chat.optional("parent_chat_id")?.ifEmpty { null }
            if (parent != null && parent !in combinedIds) chat.put("parent_chat_id", JSONObject.NULL)
        }
        val rows = decodeChatPage(combined.toString()).rows
        val rowIds = rows.flatMap { row -> listOf(row.id) + row.children.map { it.id } }
        SavedChatList(rows, rowIds.filterTo(mutableSetOf()) { it in available },
            Instant.ofEpochMilli(page?.confirmedAt ?: opened!!.confirmedAt))
    }

    private suspend fun kept(ids: Set<String>): Set<String> =
        copies.kept(ids.map { "chat:$it" }).mapTo(mutableSetOf()) { it.removePrefix("chat:") }

    private suspend fun read(name: String): ReadArray? {
        val copy = copies.read(name) ?: return null
        return try {
            val array = JSONArray(copy.bytes.decodeToString())
            decodeChatPage(array.toString())
            ids(array)
            ReadArray(array, copy.confirmedAt)
        } catch (_: JSONException) {
            copies.delete(name)
            null
        } catch (_: DateTimeParseException) {
            copies.delete(name)
            null
        }
    }

    private fun ids(array: JSONArray, result: MutableSet<String> = mutableSetOf()): Set<String> {
        for (index in 0 until array.length()) {
            val chat = array.getJSONObject(index)
            result += chat.getString("id")
            chat.optJSONArray("children")?.let { ids(it, result) }
        }
        return result
    }

    private data class ReadArray(val array: JSONArray, val confirmedAt: Long)

    private companion object {
        const val pageName = "chats"
        const val openedName = "opened"
    }
}
