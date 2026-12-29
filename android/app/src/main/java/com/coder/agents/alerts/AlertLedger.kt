package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import java.time.Instant
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONArray
import org.json.JSONObject

internal fun chatAlertKey(id: String) = "chat/$id".encodeUtf8().sha256().hex()

// Only transition markers survive process death, not chat or workspace content.
internal class AlertLedger(encoded: String? = null) {
    private data class Mark(val status: String, val time: Instant, val announced: Boolean, val unread: Boolean)
    private val seen = linkedMapOf<String, Mark>()
    private var chatsReady = false
    private var buildsReady = false

    init {
        if (encoded != null) runCatching {
            val state = JSONObject(encoded)
            val rows = state.getJSONArray("rows")
            require(rows.length() <= 256)
            for (index in 0 until rows.length()) {
                val row = rows.getJSONArray(index)
                seen[row.getString(0)] = Mark(row.getString(1), Instant.parse(row.getString(2)), row.getBoolean(3),
                    row.optBoolean(4, true))
            }
            chatsReady = state.getBoolean("chats")
            buildsReady = state.getBoolean("builds")
        }.onFailure { seen.clear(); chatsReady = false; buildsReady = false }
    }

    fun encode(): String {
        val rows = JSONArray()
        for ((key, mark) in seen) rows.put(JSONArray().put(key).put(mark.status).put(mark.time.toString())
            .put(mark.announced).put(mark.unread))
        return JSONObject().put("chats", chatsReady).put("builds", buildsReady).put("rows", rows).toString()
    }

    private fun record(key: String, mark: Mark) {
        seen.remove(key)
        seen[key] = mark
        if (seen.size > 256) seen.remove(seen.keys.first())
    }

    private fun ChatSummary.key() = chatAlertKey(id)
    private fun Workspace.key() = "build/${build.id}".encodeUtf8().sha256().hex()

    fun foreground(chat: ChatSummary, unread: Boolean = chat.unread): Boolean {
        val key = chat.key()
        val old = seen[key]
        if (old != null && old.time > chat.updatedAt) return false
        val announced = old?.announced == true && old.status == chat.status.wire
        record(key, Mark(chat.status.wire, chat.updatedAt, announced, unread))
        return !announced
    }

    private fun updateUnread(key: String, unread: Boolean): Boolean {
        val old = seen[key] ?: return false
        if (old.unread == unread) return false
        seen[key] = old.copy(unread = unread)
        return true
    }

    fun read(id: String): Boolean = updateUnread(chatAlertKey(id), false)

    fun refresh(chat: ChatSummary): Boolean {
        val key = chat.key()
        val old = seen[key] ?: return false
        return chat.updatedAt >= old.time && updateUnread(key, chat.unread)
    }

    fun isUnread(id: String): Boolean = seen[chatAlertKey(id)]?.unread == true

    fun foreground(row: Workspace): Boolean {
        val key = row.key()
        val previous = seen[key]
        if (previous?.status == BuildStatus.Failed.wire) return !previous.announced
        val announced = previous?.announced == true
        record(key, Mark(row.build.status.wire, Instant.EPOCH, announced, unread = false))
        return !announced
    }

    private fun endedUnseen(row: ChatSummary, old: Mark?, newest: Instant): Boolean {
        if (old == null) return row.unread && row.createdAt != null && row.createdAt > newest
        if (old.status == ChatStatus.Interrupting.wire) return false
        return row.unread && row.updatedAt > old.time &&
            (!old.unread || old.status == ChatStatus.RequiresAction.wire)
    }

    fun chats(rows: List<ChatSummary>, deferred: Set<String> = emptySet()): List<Pair<ChatSummary, NotificationKind>> {
        val newest = seen.values.maxOfOrNull { it.time } ?: Instant.EPOCH
        val changes = rows.mapNotNull { row ->
            val key = row.key()
            val old = seen[key]
            if (row.id in deferred) {
                if (old == null && endedUnseen(row, null, newest)) {
                    record(key, Mark(ChatStatus.Running.wire, Instant.EPOCH, announced = false, unread = false))
                }
                return@mapNotNull null
            }
            if (old != null && old.time > row.updatedAt) return@mapNotNull null
            val unseen = endedUnseen(row, old, newest)
            val kind = if (!chatsReady) null else when (row.status) {
                ChatStatus.RequiresAction -> NotificationKind.NeedsYou.takeIf { old?.status != row.status.wire }
                ChatStatus.Error -> NotificationKind.Failures.takeIf {
                    (old != null && old.status != row.status.wire) || unseen
                }
                ChatStatus.Waiting, ChatStatus.Paused -> NotificationKind.Finishes.takeIf {
                    old?.status == ChatStatus.Running.wire || unseen
                }
                ChatStatus.Running, ChatStatus.Interrupting, is ChatStatus.Unknown -> null
            }
            record(key, Mark(row.status.wire, row.updatedAt, kind != null || old?.status == row.status.wire && old.announced,
                row.unread))
            kind?.let { row to it }
        }
        chatsReady = true
        return changes
    }

    fun builds(rows: List<Workspace>): List<Workspace> {
        val changes = rows.filter { row ->
            val key = row.key()
            val old = seen[key]
            if (old?.status == BuildStatus.Failed.wire) return@filter false
            val failed = buildsReady && row.build.status == BuildStatus.Failed
            record(key, Mark(row.build.status.wire, Instant.EPOCH, failed, unread = false))
            failed
        }
        buildsReady = true
        return changes
    }
}
