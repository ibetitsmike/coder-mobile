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
internal fun messageAlertKey(id: String) = "message/$id".encodeUtf8().sha256().hex()
internal fun questionAlertKey(chat: String, question: String) = "question/$chat/$question".encodeUtf8().sha256().hex()

// Only transition markers and hashed message and question IDs survive process death, not content.
internal class AlertLedger(encoded: String? = null) {
    private data class Mark(val status: String, val time: Instant, val announced: Boolean, val unread: Boolean)
    private val seen = linkedMapOf<String, Mark>()
    private val messageIds = linkedSetOf<String>()
    private val questionIds = linkedSetOf<String>()
    private val turnQuestions = linkedMapOf<String, String>()
    private var messagesSince: Instant? = null
    private var chatsReady = false
    private var buildsReady = false

    val chatsInitialized get() = chatsReady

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
            val messages = state.optJSONObject("messages")
            if (messages != null) {
                val since = messages.opt("since")
                messagesSince = if (since == null || since == JSONObject.NULL) null else Instant.parse(since.toString())
                val ids = messages.optJSONArray("ids")
                require(ids == null || ids.length() <= 100)
                if (ids != null) for (index in 0 until ids.length()) messageIds.add(ids.getString(index))
            }
            val questions = state.optJSONArray("questions")
            require(questions == null || questions.length() <= 100)
            if (questions != null) for (index in 0 until questions.length()) questionIds.add(questions.getString(index))
            val turnQuestions = state.optJSONArray("turn_questions")
            require(turnQuestions == null || turnQuestions.length() <= 100)
            if (turnQuestions != null) for (index in 0 until turnQuestions.length()) {
                val row = turnQuestions.getJSONArray(index)
                this.turnQuestions[row.getString(0)] = row.getString(1)
            }
        }.onFailure {
            seen.clear(); chatsReady = false; buildsReady = false
            messageIds.clear(); messagesSince = null
            questionIds.clear(); this.turnQuestions.clear()
        }
    }

    fun encode(): String {
        val rows = JSONArray()
        for ((key, mark) in seen) rows.put(JSONArray().put(key).put(mark.status).put(mark.time.toString())
            .put(mark.announced).put(mark.unread))
        val ids = JSONArray()
        messageIds.forEach(ids::put)
        val messages = JSONObject().put("since", messagesSince?.toString() ?: JSONObject.NULL).put("ids", ids)
        val questions = JSONArray()
        questionIds.forEach(questions::put)
        val turnQuestions = JSONArray()
        for ((chat, question) in this.turnQuestions) turnQuestions.put(JSONArray().put(chat).put(question))
        return JSONObject().put("chats", chatsReady).put("builds", buildsReady).put("rows", rows)
            .put("messages", messages).put("questions", questions).put("turn_questions", turnQuestions).toString()
    }

    private fun rememberMessage(id: String): Boolean {
        val added = messageIds.add(messageAlertKey(id))
        if (messageIds.size > 100) messageIds.remove(messageIds.first())
        return added
    }

    fun message(item: InboxItem): Boolean {
        if (!item.message) return false
        val fresh = rememberMessage(item.id)
        return fresh && item.unread
    }

    fun messages(rows: List<InboxItem>): List<InboxItem> {
        val since = messagesSince
        val fresh = mutableListOf<InboxItem>()
        for (row in rows) {
            if (!row.message) continue
            val isNew = rememberMessage(row.id)
            if (isNew && row.unread && since != null && row.created >= since) fresh += row
        }
        val newest = rows.maxOfOrNull { it.created }
        val newestMessage = rows.filter { it.message }.maxOfOrNull { it.created }
        // The first page is a quiet baseline across all rows; later pages use agent rows only.
        messagesSince = when {
            since == null -> newest ?: Instant.EPOCH
            newestMessage == null -> since
            else -> maxOf(since, newestMessage)
        }
        return fresh.sortedBy { it.created }
    }

    fun forgetMessages() {
        messagesSince = null
    }

    fun announced(chat: String, question: String): Boolean = questionAlertKey(chat, question) in questionIds

    fun announce(chat: String, question: String): Boolean {
        val added = questionIds.add(questionAlertKey(chat, question))
        if (added && questionIds.size > 100) questionIds.remove(questionIds.first())
        return added
    }

    fun announcedWhileRunning(chat: String, question: String): Boolean =
        turnQuestions[chatAlertKey(chat)] == questionAlertKey(chat, question)

    fun hasRunningQuestion(chat: String): Boolean = chatAlertKey(chat) in turnQuestions

    fun announceWhileRunning(chat: String, question: String): Boolean {
        val key = chatAlertKey(chat)
        val questionKey = questionAlertKey(chat, question)
        if (turnQuestions[key] == questionKey) return false
        turnQuestions.remove(key)
        turnQuestions[key] = questionKey
        if (turnQuestions.size > 100) turnQuestions.remove(turnQuestions.keys.first())
        return true
    }

    fun endTurn(chat: String): Boolean = turnQuestions.remove(chatAlertKey(chat)) != null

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
                    old?.status != row.status.wire || unseen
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
